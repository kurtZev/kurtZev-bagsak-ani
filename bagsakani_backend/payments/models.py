from django.db import models, transaction
from django.conf import settings


class PaymentMethod(models.Model):
    """
    Represents a payment method saved by a buyer.
    
    SECURITY NOTE:
    Never store full card numbers, CVVs, card PINs, or banking passwords.
    Only store payment type, provider, masked display name, and last 4 digits.
    """
    class PaymentType(models.TextChoices):
        COD = 'COD', 'Cash on Delivery'
        E_WALLET = 'E_WALLET', 'E-Wallet'
        CARD = 'CARD', 'Credit/Debit Card'
        BANK_TRANSFER = 'BANK_TRANSFER', 'Bank Transfer'

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='payment_methods',
        help_text='The authenticated buyer who owns this payment method.'
    )
    payment_type = models.CharField(
        max_length=30,
        choices=PaymentType.choices,
        default=PaymentType.COD,
        help_text='Type of payment method (COD, E_WALLET, CARD, BANK_TRANSFER).'
    )
    provider = models.CharField(
        max_length=50,
        help_text='Payment provider name (e.g. Cash on Delivery, GCash, Maya, Visa, Mastercard, BDO).'
    )
    display_name = models.CharField(
        max_length=100,
        help_text='User-friendly display name (e.g. Cash on Delivery, GCash - 0917***4567, Visa ending in 1234).'
    )
    last_four = models.CharField(
        max_length=4,
        blank=True,
        default='',
        help_text='Last 4 digits of card/account number, if applicable. Never store full numbers.'
    )
    is_default = models.BooleanField(
        default=False,
        db_index=True,
        help_text='Designates whether this payment method is the default for checkout.'
    )
    created_at = models.DateTimeField(
        auto_now_add=True,
        help_text='Timestamp when the payment method was created.'
    )
    updated_at = models.DateTimeField(
        auto_now=True,
        help_text='Timestamp when the payment method was last updated.'
    )

    class Meta:
        ordering = ['-is_default', '-created_at']
        verbose_name = 'Payment Method'
        verbose_name_plural = 'Payment Methods'

    def __str__(self):
        return f"{self.display_name} ({self.user.email}){' [Default]' if self.is_default else ''}"

    def save(self, *args, **kwargs):
        with transaction.atomic():
            # If this is the user's only payment method, make it default automatically
            if not self.pk:
                existing_count = PaymentMethod.objects.filter(user=self.user).count()
                if existing_count == 0:
                    self.is_default = True

            # If setting as default, unset any other defaults for this user
            if self.is_default:
                PaymentMethod.objects.filter(user=self.user, is_default=True).exclude(pk=self.pk).update(is_default=False)

            super().save(*args, **kwargs)

    def delete(self, *args, **kwargs):
        with transaction.atomic():
            was_default = self.is_default
            user = self.user
            super().delete(*args, **kwargs)

            # If the default payment method was deleted, promote the next newest one
            if was_default:
                next_payment_method = PaymentMethod.objects.filter(user=user).order_by('-created_at').first()
                if next_payment_method:
                    next_payment_method.is_default = True
                    next_payment_method.save(update_fields=['is_default', 'updated_at'])
