from django.db import models
from django.conf import settings
from django.utils.translation import gettext_lazy as _


class SellerProfile(models.Model):
    """
    SellerProfile model storing seller application details, verification info, and shop info.
    Supports 2-tier verification: Individual Farmer vs Agri-Business / Cooperative.
    """

    class Status(models.TextChoices):
        PENDING = 'PENDING', _('Pending')
        APPROVED = 'APPROVED', _('Approved')
        REJECTED = 'REJECTED', _('Rejected')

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
    description = models.TextField(blank=True, default='')
    shop_image = models.ImageField(upload_to='shops/', blank=True, null=True)

    # Verification Fields
    verification_doc_type = models.CharField(
        max_length=100,
        blank=True,
        default='',
        help_text='e.g. RSBSA Farmer ID, Gov Valid ID, Barangay Cert, DTI/SEC, Business Permit, BIR 2303'
    )
    id_or_permit_number = models.CharField(max_length=100, blank=True, default='')
    verification_document = models.ImageField(
        upload_to='seller_verifications/',
        blank=True,
        null=True,
        help_text='Photo of Gov ID, RSBSA ID, or Business Permit'
    )

    status = models.CharField(
        max_length=20,
        choices=Status.choices,
        default=Status.PENDING,
        db_index=True
    )
    rejection_reason = models.TextField(blank=True, null=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Seller Profile')
        verbose_name_plural = _('Seller Profiles')
        ordering = ['-created_at']

    def __str__(self):
        return f"{self.shop_name} ({self.user.email}) - {self.get_seller_type_display()} [{self.status}]"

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

    def reject(self, reason=None):
        """
        Rejects the seller application.
        """
        self.status = self.Status.REJECTED
        if reason:
            self.rejection_reason = reason
        self.save(update_fields=['status', 'rejection_reason', 'updated_at'])
