from datetime import timedelta

from django.conf import settings
from django.core.exceptions import ValidationError
from django.core.validators import MinValueValidator, MaxValueValidator
from django.db import models
from django.utils import timezone
from django.utils.translation import gettext_lazy as _

from orders.models import Order
from products.models import Product
from sellers.models import SellerProfile

# A buyer may still correct a fresh review; after this window it is frozen so
# sellers cannot be re-rated long after the transaction.
REVIEW_EDIT_WINDOW_DAYS = 7

# Guard rails for the written review and the attached photos.
MAX_REVIEW_TEXT_LENGTH = 1000
MAX_PHOTOS_PER_REVIEW = 5
MAX_PHOTO_BYTES = 5 * 1024 * 1024
ALLOWED_PHOTO_EXTENSIONS = ('jpg', 'jpeg', 'png', 'webp')


class Review(models.Model):
    """
    A buyer's 1-5 star rating of a seller for one completed order.

    The order/buyer/seller relationships are the existing BagSakAni ones —
    nothing about a user or a transaction is duplicated here.

    ``product`` is the exact listing the review is about. It is resolved by
    the server from the order's own line items (never from a name, never
    trusted from the client) and is only set when that product belongs to
    ``seller``. It stays empty for a shop-level review of a multi-product
    order, and becomes empty if the listing is later deleted, so the review
    is kept for the seller's rating without ever surfacing on another
    product's page.
    """

    class Rating(models.IntegerChoices):
        VERY_POOR = 1, _('Very Poor')
        POOR = 2, _('Poor')
        AVERAGE = 3, _('Average')
        GOOD = 4, _('Good')
        EXCELLENT = 5, _('Excellent')

    order = models.ForeignKey(
        Order,
        on_delete=models.CASCADE,
        related_name='reviews',
        db_index=True
    )
    buyer = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='written_reviews',
        db_index=True
    )
    seller = models.ForeignKey(
        SellerProfile,
        on_delete=models.CASCADE,
        related_name='reviews',
        db_index=True
    )
    product = models.ForeignKey(
        Product,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='reviews',
    )
    rating = models.PositiveSmallIntegerField(
        choices=Rating.choices,
        validators=[MinValueValidator(1), MaxValueValidator(5)],
        db_index=True
    )
    review_text = models.TextField(blank=True, default='', max_length=MAX_REVIEW_TEXT_LENGTH)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Review')
        verbose_name_plural = _('Reviews')
        ordering = ['-created_at']
        constraints = [
            # One review per buyer per seller per transaction. Single-seller
            # orders — the common case — therefore allow exactly one review.
            models.UniqueConstraint(
                fields=['order', 'seller'],
                name='unique_review_per_order_seller'
            ),
            models.CheckConstraint(
                condition=models.Q(rating__gte=1) & models.Q(rating__lte=5),
                name='review_rating_between_1_and_5'
            ),
        ]
        indexes = [
            models.Index(fields=['seller', '-created_at']),
            models.Index(fields=['buyer', '-created_at']),
            models.Index(fields=['product', '-created_at']),
        ]

    def __str__(self):
        return f"{self.buyer.email} rated {self.seller.shop_name} {self.rating}★ (Order #{self.order.order_number})"

    def clean(self):
        super().clean()
        _check_product_matches_seller(self)

    def save(self, *args, **kwargs):
        # Last line of defence for every write path (API, admin, shell): a
        # review can never point at a product another seller owns. Edits that
        # only touch the rating/text skip the lookup.
        update_fields = kwargs.get('update_fields')
        if update_fields is None or 'product' in update_fields or 'seller' in update_fields:
            _check_product_matches_seller(self)
        super().save(*args, **kwargs)

    @property
    def rating_label(self) -> str:
        return self.Rating(self.rating).label

    @property
    def is_editable(self) -> bool:
        """True while the buyer is still inside the correction window."""
        return timezone.now() <= self.created_at + timedelta(days=REVIEW_EDIT_WINDOW_DAYS)


def _check_product_matches_seller(review):
    if review.product_id is None or review.seller_id is None:
        return
    owner_id = (
        Product.objects.filter(pk=review.product_id)
        .values_list('seller_id', flat=True)
        .first()
    )
    if owner_id is not None and owner_id != review.seller_id:
        raise ValidationError(
            {'product': 'This product does not belong to the reviewed seller.'}
        )


class ReviewPhoto(models.Model):
    """
    A photo of the goods the buyer actually received.

    Only the file path is stored in PostgreSQL — the binary lives in the same
    media storage the rest of BagSakAni already uses for product and shop
    images, and is served through its URL.
    """
    review = models.ForeignKey(
        Review,
        on_delete=models.CASCADE,
        related_name='photos',
        db_index=True
    )
    image = models.ImageField(upload_to='reviews/')
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = _('Review Photo')
        verbose_name_plural = _('Review Photos')
        ordering = ['id']

    def __str__(self):
        return f"Photo #{self.pk} for review #{self.review_id}"
