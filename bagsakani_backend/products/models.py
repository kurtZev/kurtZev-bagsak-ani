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
    # Honest words about the goods (size, small marks, ripeness), shown to
    # buyers before they order (owner 2026-12-09: farmers are transparent).
    condition_note = models.CharField(max_length=200, blank=True, default='', db_default='')
    available_for_delivery = models.BooleanField(default=True)
    is_available = models.BooleanField(default=True, db_index=True)
    # Last time any price of this listing changed (ProductPriceChange); buyers see "Price updated today".
    price_changed_at = models.DateTimeField(null=True, blank=True)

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
    # The AI scan is advisory only. A NOT_FRESH or uncertain result never
    # hides or blocks a listing; it flags it here for staff to look at.
    ai_flagged = models.BooleanField(default=False, db_default=False, db_index=True)
    ai_flagged_at = models.DateTimeField(null=True, blank=True)

    # ── Freshness facts (what buyers trust instead of the AI) ───────────────
    # When it was harvested / caught / produced (eggs, dried fish) /
    # slaughtered (meat). Which one is set by commodity.freshness_fact.
    fresh_since = models.DateTimeField(null=True, blank=True)

    class PhotoSource(models.TextChoices):
        CAMERA = 'CAMERA', _('Taken in the app camera')
        GALLERY = 'GALLERY', _('Picked from the gallery')

    photo_source = models.CharField(max_length=8, choices=PhotoSource.choices, blank=True, default='', db_default='')
    photo_taken_at = models.DateTimeField(null=True, blank=True)
    # fresh_since (or harvest_date) + commodity.shelf_life_hours. After it,
    # the listing is hidden from buyers (products.services.visibility).
    # Computed in save(); NULL = no catalogue entry / pre-order / no date.
    expires_at = models.DateTimeField(null=True, blank=True, db_index=True)

    # Live animals (commodity.sale_rule == LIVE_ONLY).
    live_weight_kg = models.DecimalField(max_digits=8, decimal_places=2, null=True, blank=True)
    age_months = models.PositiveSmallIntegerField(null=True, blank=True)
    vaccination_note = models.CharField(max_length=255, blank=True, default='', db_default='')
    # Vet health certificate / shipping permit to move the animal between towns.
    has_shipping_permit = models.BooleanField(default=False, db_default=False)

    # Meat (commodity.sale_rule == ACCREDITED_ONLY): proof that it came from an
    # NMIS-accredited slaughterhouse, approved by staff before buyers see it.
    class Accreditation(models.TextChoices):
        PENDING = 'PENDING', _('Waiting for staff check')
        APPROVED = 'APPROVED', _('Approved')
        REJECTED = 'REJECTED', _('Rejected')

    accreditation_proof = models.FileField(upload_to='accreditation/', blank=True, null=True)
    accreditation_status = models.CharField(
        max_length=10, choices=Accreditation.choices, blank=True, default='', db_default='', db_index=True,
    )
    accreditation_note = models.CharField(max_length=255, blank=True, default='', db_default='')
    accreditation_reviewed_at = models.DateTimeField(null=True, blank=True)
    accreditation_reviewed_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+',
    )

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

    # ── Freshness facts ─────────────────────────────────────────────────────

    def freshness_start(self):
        """fresh_since, else the start of harvest_date (Manila time), else None."""
        if self.fresh_since:
            return self.fresh_since
        if self.harvest_date:
            from datetime import datetime, time
            return timezone.make_aware(datetime.combine(self.harvest_date, time.min))
        return None

    def compute_expires_at(self):
        if self.is_preorder or self.commodity_id is None:
            return None
        start = self.freshness_start()
        if start is None:
            return None
        return start + timedelta(hours=self.commodity.shelf_life_hours)

    @property
    def is_expired(self) -> bool:
        return self.expires_at is not None and timezone.now() >= self.expires_at

    @property
    def photo_is_old(self) -> bool:
        """No in-app camera timestamp, or the photo is older than PHOTO_OLD_HOURS."""
        if self.photo_source != self.PhotoSource.CAMERA or self.photo_taken_at is None:
            return True
        return timezone.now() - self.photo_taken_at > timedelta(hours=settings.PHOTO_OLD_HOURS)

    def save(self, *args, **kwargs):
        expires_at = self.compute_expires_at()
        if expires_at != self.expires_at:
            self.expires_at = expires_at
            update_fields = kwargs.get('update_fields')
            if update_fields is not None:
                kwargs['update_fields'] = set(update_fields) | {'expires_at'}
        super().save(*args, **kwargs)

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


class FreshnessCheck(models.Model):
    """
    The buyer's answer to "Was it fresh?" for one delivered order line, given
    within settings.FRESHNESS_CHECK_WINDOW_HOURS of the order being completed.
    "No" opens a refund request for staff (the seller's payout should wait for
    it) and every answer feeds the seller's freshness rating.
    """

    class Refund(models.TextChoices):
        OPEN = 'OPEN', _('Waiting for staff')
        REFUNDED = 'REFUNDED', _('Refunded or replaced')
        DECLINED = 'DECLINED', _('Declined')

    order_item = models.OneToOneField('orders.OrderItem', on_delete=models.CASCADE, related_name='freshness_check')
    buyer = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='freshness_checks')
    seller = models.ForeignKey(SellerProfile, on_delete=models.CASCADE, related_name='freshness_checks')
    product = models.ForeignKey(Product, on_delete=models.SET_NULL, null=True, blank=True, related_name='freshness_checks')
    is_fresh = models.BooleanField()
    photo = models.ImageField(upload_to='freshness_checks/', blank=True, null=True)
    note = models.CharField(max_length=500, blank=True, default='')
    refund_status = models.CharField(max_length=10, choices=Refund.choices, blank=True, default='', db_index=True)
    staff_note = models.CharField(max_length=500, blank=True, default='')
    resolved_at = models.DateTimeField(null=True, blank=True)
    resolved_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+',
    )
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        ordering = ['-created_at']

    def __str__(self):
        return f"Freshness check #{self.pk} ({'fresh' if self.is_fresh else 'NOT fresh'})"


class ProductPriceChange(models.Model):
    """
    One change of a listing's price: the standard price, an option's price,
    the Bagsak Presyo price, a scheduled sale or a bulk tier (who, old, new,
    when). The farmer and staff see the rows; buyers only see "Price updated
    today". A big jump or many changes in a day is flagged for staff, never
    blocked.
    """

    class Kind(models.TextChoices):
        PRICE = 'PRICE', 'Price'
        VARIANT = 'VARIANT', 'Size or grade price'
        BAGSAK = 'BAGSAK', 'Bagsak Presyo price'
        SALE = 'SALE', 'Scheduled sale price'
        BULK = 'BULK', 'Bulk price'

    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name='price_changes')
    kind = models.CharField(max_length=8, choices=Kind.choices)
    label = models.CharField(max_length=120, blank=True, default='')
    old_price = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    new_price = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    changed_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                   related_name='+')
    changed_at = models.DateTimeField(auto_now_add=True, db_index=True)
    flagged = models.BooleanField(default=False, db_index=True)
    flag_reason = models.CharField(max_length=200, blank=True, default='')

    class Meta:
        ordering = ['-changed_at', '-id']

    def __str__(self):
        return f'{self.product_id} {self.kind} {self.label} {self.old_price} -> {self.new_price}'
