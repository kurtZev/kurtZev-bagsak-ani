"""
What BagsakAni recorded as paid to SmartPath (owner 2026-12-10).

BagsakAni's own record of "we paid SmartPath". It never marks anything paid
on SmartPath's side: SmartPath confirms each payment in its own system
(SmartPath Ops). A record typed by mistake is voided, never deleted, so the
trail always adds up.
"""
from decimal import Decimal

from django.conf import settings
from django.core.validators import MinValueValidator, RegexValidator
from django.db import models

MONTH_RE = RegexValidator(r'^\d{4}-(0[1-9]|1[0-2])$', 'Write the month as YYYY-MM, e.g. 2027-01.')


class SmartPathPayment(models.Model):
    month = models.CharField(max_length=7, validators=[MONTH_RE],
                             help_text='The month this payment is for (YYYY-MM).')
    amount = models.DecimalField(max_digits=12, decimal_places=2,
                                 validators=[MinValueValidator(Decimal('0.01'))])
    paid_on = models.DateField()
    reference = models.CharField(max_length=80, help_text='The reference number of the transfer.')
    note = models.TextField(blank=True, default='')
    recorded_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, blank=True, on_delete=models.SET_NULL,
                                    related_name='+')
    created_at = models.DateTimeField(auto_now_add=True)
    voided_at = models.DateTimeField(null=True, blank=True)
    voided_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, blank=True, on_delete=models.SET_NULL,
                                  related_name='+')

    class Meta:
        ordering = ['-month', '-paid_on', '-id']
        verbose_name = 'payment to SmartPath'
        verbose_name_plural = 'payments to SmartPath'
        constraints = [models.CheckConstraint(condition=models.Q(amount__gt=0), name='smartpath_payment_amount_gt_0')]
        indexes = [models.Index(fields=['month'])]

    def __str__(self):
        return f'{self.month}: PHP {self.amount} ({self.reference})'


def _smartpath_qr_upload_to(instance, filename):
    from subscriptions.models import _random_name

    return _random_name('smartpath_payment_qr', filename)


class SmartPathPaymentAccount(models.Model):
    """
    Where a farmer pays his SmartPath Delivery subscription (owner 2026-12-10:
    the own-vehicle seat is SmartPath's subscription, paid to SmartPath
    directly, not to BagsakAni). One row, filled in by the owner in Admin; the
    app reads it on the seat payment screen. When it is not set, the seat
    payment says it is not available yet. Past payments keep the account they
    were sent to (Payment.details).
    """
    SINGLETON_PK = 1
    QR_MAX_MB = 2

    provider = models.CharField(max_length=30, default='GCash')
    account_name = models.CharField('Account name', max_length=100)
    account_number = models.CharField('Mobile number', max_length=20, help_text='e.g. 09171234567.')
    qr_code = models.ImageField('QR code', upload_to=_smartpath_qr_upload_to, blank=True,
                                help_text=f'Optional "Receive money" QR image (JPG, PNG or WEBP, under {QR_MAX_MB}MB).')
    instructions = models.TextField('Payment instructions', blank=True, default='')
    is_active = models.BooleanField('Taking payments', default=True,
                                    help_text='Untick to stop new SmartPath Delivery subscription payments.')
    updated_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                   related_name='+')
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = 'SmartPath payment account (Delivery subscription)'
        verbose_name_plural = 'SmartPath payment account (Delivery subscription)'

    def __str__(self):
        return f'{self.provider}: {self.account_name}'

    def clean(self):
        from django.core.exceptions import ValidationError
        from rest_framework.exceptions import ValidationError as DRFValidationError

        from config.upload_validation import validate_image_upload

        number = ''.join(ch for ch in (self.account_number or '') if ch.isdigit())
        if not (len(number) == 11 and number.startswith('09')):
            raise ValidationError({'account_number': 'Enter an 11-digit mobile number starting with 09.'})
        self.account_number = number
        self.account_name = (self.account_name or '').strip()
        if not self.account_name:
            raise ValidationError({'account_name': 'Enter the name registered to the account.'})
        qr = self.qr_code
        if qr and not getattr(qr, '_committed', True):
            try:
                validate_image_upload(qr.file, max_mb=self.QR_MAX_MB, field_label='QR code', strip_metadata=False)
            except DRFValidationError as exc:
                raise ValidationError({'qr_code': [str(msg) for msg in exc.detail]})

    def save(self, *args, **kwargs):
        self.pk = self.SINGLETON_PK
        super().save(*args, **kwargs)

    @classmethod
    def current(cls):
        acct = cls.objects.filter(pk=cls.SINGLETON_PK, is_active=True).first()
        if acct is None or not acct.account_number or not acct.account_name:
            return None
        return acct
