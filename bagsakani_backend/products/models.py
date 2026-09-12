import os
import uuid
from decimal import Decimal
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
    municipality = models.CharField(max_length=100, default='Barotac Nuevo', db_index=True)
    district = models.CharField(max_length=100, default='4th District', db_index=True)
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

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Product')
        verbose_name_plural = _('Products')
        ordering = ['-created_at']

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
