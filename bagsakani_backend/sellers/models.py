from django.db import models
from django.conf import settings
from django.utils.translation import gettext_lazy as _

from config.storage_backends import get_verification_storage

# The shop bio a seller writes about their own store. Kept short so it stays
# readable in the shop header; the app shows the same counter while typing.
MAX_SHOP_DESCRIPTION_LENGTH = 200


class SellerProfile(models.Model):
    """
    SellerProfile model storing seller application details, verification info, and shop info.
    Supports 2-tier verification: Individual Farmer vs Agri-Business / Cooperative.
    """

    class Status(models.TextChoices):
        PENDING = 'PENDING', _('Pending')
        APPROVED = 'APPROVED', _('Approved')
        REJECTED = 'REJECTED', _('Rejected')
        # The owner deleted their account; the shop left the marketplace.
        CLOSED = 'CLOSED', _('Closed (account deleted)')

    class SellerType(models.TextChoices):
        FARMER = 'FARMER', _('Individual Local Farmer')
        BUSINESS = 'BUSINESS', _('Agri-Business / Cooperative')

    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='seller_profile'
    )
    shop_name = models.CharField(max_length=255)
    owner_name = models.CharField(max_length=255, blank=True, default='')
    seller_type = models.CharField(
        max_length=20,
        choices=SellerType.choices,
        default=SellerType.FARMER,
        db_index=True
    )
    produce_type = models.CharField(max_length=100, blank=True, default='')
    phone = models.CharField(max_length=50, blank=True, default='')
    address = models.TextField(blank=True, default='')

    # The store's barangay, shown under the store name on the buyers' map so a
    # buyer recognises the neighbourhood without reading the full address.
    barangay = models.CharField(max_length=255, blank=True, default='')

    # Farm / business coordinates picked on the map. Nullable so sellers who
    # registered before the map feature keep working with a text address only;
    # the pair is always written together (see sellers.serializers).
    latitude = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        null=True,
        blank=True,
        help_text=_('Farm / business latitude, selected on the map')
    )
    longitude = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        null=True,
        blank=True,
        help_text=_('Farm / business longitude, selected on the map')
    )

    # The shop bio, written by the seller. Blank is a normal, supported state:
    # buyers simply see no bio at all when the seller has not written one.
    description = models.TextField(blank=True, default='')
    shop_image = models.ImageField(upload_to='shops/', blank=True, null=True)

    # Storefront opening hours, shown to buyers browsing the Nearby Stores map.
    # Nullable: sellers who registered before this feature simply have none.
    opening_time = models.TimeField(
        null=True,
        blank=True,
        help_text=_('Time the store / farm opens to buyers')
    )
    closing_time = models.TimeField(
        null=True,
        blank=True,
        help_text=_('Time the store / farm closes to buyers')
    )

    # Fulfillment capability — buyers may only choose Delivery at checkout when
    # the seller has confirmed they can personally provide or arrange it.
    delivery_enabled = models.BooleanField(
        default=False,
        db_index=True,
        help_text=_('Seller is capable of providing or arranging delivery for their products')
    )

    # ── Pro store customization ─────────────────────────────────────────────
    # Written only while the seller holds an active Pro/Premium plan (see
    # MySellerProfileView). Kept when a plan lapses; the banner simply stops
    # being shown to buyers until the seller renews.
    banner_image = models.ImageField(upload_to='shop_banners/', blank=True, null=True)
    # Operating days as weekday codes, e.g. ["MON", "TUE", "SAT"]. Empty means
    # the seller has not said.
    operating_days = models.JSONField(default=list, blank=True)
    # Most delivery orders the seller accepts per day; null means no cap.
    delivery_max_orders_per_day = models.PositiveIntegerField(null=True, blank=True)
    delivery_notes = models.CharField(max_length=255, blank=True, default='')

    # Verification Fields
    verification_doc_type = models.CharField(
        max_length=100,
        blank=True,
        default='',
        help_text='e.g. RSBSA Farmer ID, Gov Valid ID, Barangay Cert, DTI/SEC, Business Permit, BIR 2303'
    )
    id_or_permit_number = models.CharField(max_length=100, blank=True, default='')
    # A FileField (not ImageField) because the private seller-verifications
    # bucket also accepts PDFs (business permits, BIR forms, etc.) alongside
    # photos of a Gov/RSBSA ID. Content is still verified in
    # sellers.serializers (image bytes via Pillow, or the PDF magic number) -
    # this field only decides what the ORM/admin accept as a value.
    # Stored in the private Supabase bucket via `storage`; every read of
    # `.url` returns a short-lived signed URL rather than a public link.
    verification_document = models.FileField(
        upload_to='seller_verifications/',
        storage=get_verification_storage,
        blank=True,
        null=True,
        help_text='Photo of Gov ID, RSBSA ID, or Business Permit, or a PDF business permit'
    )

    status = models.CharField(
        max_length=20,
        choices=Status.choices,
        default=Status.PENDING,
        db_index=True
    )
    rejection_reason = models.TextField(blank=True, null=True)

    # Seller identity verification (seller_verification app): government ID,
    # selfie and mobile number checked, then approved by an admin. Separate
    # from `status` above (the shop application) and from User.is_verified
    # (the email address). Only seller_verification.services.workflow sets it.
    identity_verified = models.BooleanField(default=False, db_index=True)
    identity_verified_at = models.DateTimeField(null=True, blank=True)

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Seller Profile')
        verbose_name_plural = _('Seller Profiles')
        ordering = ['-created_at']

    def __str__(self):
        return f"{self.shop_name} ({self.user.email}) - {self.get_seller_type_display()} [{self.status}]"

    @property
    def has_map_location(self):
        """True once the seller has pinned their farm on the map."""
        return self.latitude is not None and self.longitude is not None

    @property
    def is_discoverable_store(self):
        """
        Whether this shop may appear on the buyers' Nearby Stores map.

        A shop is only public once an administrator has approved it *and* the
        seller has pinned a location; everything else (pending, rejected, or
        simply unpinned) keeps working normally but stays off the map.
        """
        return self.is_approved and self.has_map_location

    @property
    def is_approved(self):
        return self.status == self.Status.APPROVED

    @property
    def is_pending(self):
        return self.status == self.Status.PENDING

    @property
    def is_rejected(self):
        return self.status == self.Status.REJECTED

    def approve(self):
        """
        Approves the seller application and promotes user to SELLER role.
        """
        from accounts.models import User
        self.status = self.Status.APPROVED
        self.rejection_reason = None
        self.save(update_fields=['status', 'rejection_reason', 'updated_at'])

        if self.user.role != User.Role.SELLER and self.user.role != User.Role.ADMIN:
            self.user.role = User.Role.SELLER
            self.user.save(update_fields=['role', 'updated_at'])

        # The one-time 14-day trial starts the moment the seller is approved
        # (a no-op when this account or email has already had it).
        from subscriptions.entitlements import get_subscription
        get_subscription(self.user)

    def reject(self, reason=None):
        """
        Rejects the seller application.
        """
        self.status = self.Status.REJECTED
        if reason:
            self.rejection_reason = reason
        self.save(update_fields=['status', 'rejection_reason', 'updated_at'])


class SellerLocation(models.Model):
    """
    An additional place a Premium seller operates from — a farm, pickup
    point, store or warehouse.

    Seller-only data: it never touches the buyer's own location
    (accounts.BuyerLocation, addresses.Address, or an order's drop-off pin),
    and the store's primary pin stays on SellerProfile. Rows survive a
    downgrade; they stop being public and editable until Premium returns.
    """
    class LocationType(models.TextChoices):
        MAIN_FARM = 'MAIN_FARM', _('Main farm')
        PICKUP_POINT = 'PICKUP_POINT', _('Pickup point')
        STORE = 'STORE', _('Store')
        SECONDARY_FARM = 'SECONDARY_FARM', _('Secondary farm')
        WAREHOUSE = 'WAREHOUSE', _('Warehouse')
        OTHER = 'OTHER', _('Other')

    seller = models.ForeignKey(SellerProfile, on_delete=models.CASCADE, related_name='locations')
    name = models.CharField(max_length=120)
    location_type = models.CharField(max_length=20, choices=LocationType.choices, default=LocationType.STORE)
    address = models.CharField(max_length=255, blank=True, default='')
    barangay = models.CharField(max_length=255, blank=True, default='')
    latitude = models.DecimalField(max_digits=10, decimal_places=6)
    longitude = models.DecimalField(max_digits=10, decimal_places=6)
    contact_number = models.CharField(max_length=50, blank=True, default='')
    notes = models.CharField(max_length=255, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Seller Location')
        verbose_name_plural = _('Seller Locations')
        ordering = ['created_at', 'id']

    def __str__(self):
        return f"{self.seller.shop_name}: {self.name} ({self.get_location_type_display()})"


class SellerFollow(models.Model):
    """
    One buyer following one shop.

    The relationship *is* the follower count: it is always counted from these
    rows, so there is no separate integer on the shop that could drift out of
    sync. The unique constraint makes a duplicate follow impossible, which is
    what keeps the count exact.
    """

    follower = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='seller_follows',
        db_index=True
    )
    seller = models.ForeignKey(
        SellerProfile,
        on_delete=models.CASCADE,
        related_name='followers',
        db_index=True
    )
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        verbose_name = _('Seller Follow')
        verbose_name_plural = _('Seller Follows')
        ordering = ['-created_at']
        constraints = [
            models.UniqueConstraint(
                fields=['follower', 'seller'],
                name='unique_follower_per_seller'
            ),
        ]

    def __str__(self):
        return f"{self.follower.email} follows {self.seller.shop_name}"
