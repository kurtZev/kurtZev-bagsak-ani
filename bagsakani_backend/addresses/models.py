from django.db import models, transaction
from django.conf import settings
from django.utils.translation import gettext_lazy as _


class Address(models.Model):
    """
    Buyer delivery address model supporting single-default address per user.
    """
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='addresses',
        db_index=True
    )
    full_name = models.CharField(max_length=255)
    phone = models.CharField(max_length=20)
    street = models.CharField(max_length=255)
    barangay = models.CharField(max_length=255)
    city = models.CharField(max_length=255)
    province = models.CharField(max_length=255)
    postal_code = models.CharField(max_length=20)
    latitude = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        null=True,
        blank=True,
        help_text=_('Address latitude for recommendation fallback')
    )
    longitude = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        null=True,
        blank=True,
        help_text=_('Address longitude for recommendation fallback')
    )
    is_default = models.BooleanField(default=False, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Address')
        verbose_name_plural = _('Addresses')
        ordering = ['-is_default', '-created_at']

    def __str__(self):
        default_str = " [Default]" if self.is_default else ""
        return f"{self.full_name} - {self.street}, {self.barangay}, {self.city}, {self.province} ({self.user.email}){default_str}"

    @property
    def formatted_address(self):
        """Returns the full formatted address string."""
        return f"{self.street}, {self.barangay}, {self.city}, {self.province} {self.postal_code}"

    def save(self, *args, **kwargs):
        with transaction.atomic():
            # If this is the user's first address, ensure it is set as default
            if not self.pk:
                has_addresses = Address.objects.filter(user=self.user).exists()
                if not has_addresses:
                    self.is_default = True

            # If marked as default, unset is_default on all other addresses of this user
            if self.is_default and self.user_id:
                Address.objects.filter(user=self.user, is_default=True).exclude(pk=self.pk).update(is_default=False)

            super().save(*args, **kwargs)
