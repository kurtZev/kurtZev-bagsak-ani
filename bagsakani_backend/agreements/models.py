"""
The BagsakAni Seller Agreement and every seller's acceptance of it.

* ``SellerAgreement`` is one version of the agreement text. Once published
  its text can no longer change: a new version is a new row, so the text a
  seller accepted is always the text on record.
* ``SellerAgreementAcceptance`` is one seller accepting one version. Rows are
  append-only (never edited or deleted); accepting a later version adds a
  new row and leaves the earlier ones in place.

Which version a seller must have accepted is decided in ``services``.
"""
import hashlib

from django.conf import settings
from django.core.exceptions import ValidationError
from django.db import models
from django.utils import timezone
from django.utils.translation import gettext_lazy as _


class SellerAgreement(models.Model):
    version = models.CharField(max_length=20, unique=True, help_text=_('e.g. 1.0, 1.1, 2.0'))
    title = models.CharField(max_length=200, default='BagsakAni Seller Agreement')
    effective_date = models.DateField(help_text=_('The date this version takes effect (Philippine time).'))
    content = models.TextField(
        help_text=_('Plain text. Lines starting with "## " are section headings.'),
    )
    summary_of_changes = models.TextField(blank=True, default='')
    requires_reacceptance = models.BooleanField(
        default=True,
        help_text=_(
            'Material change: every seller must read and accept this version before selling again. '
            'Untick only for wording fixes that do not change any seller obligation.'
        ),
    )
    is_published = models.BooleanField(default=False, db_index=True)
    published_at = models.DateTimeField(null=True, blank=True)
    created_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='+',
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-effective_date', '-id']
        verbose_name = _('Seller Agreement version')
        verbose_name_plural = _('Seller Agreement versions')

    def __str__(self):
        state = 'published' if self.is_published else 'draft'
        return f'{self.title} v{self.version} ({state}, effective {self.effective_date})'

    @property
    def content_sha256(self):
        return hashlib.sha256(self.content.encode('utf-8')).hexdigest()

    def save(self, *args, **kwargs):
        if self.pk:
            previous = SellerAgreement.objects.filter(pk=self.pk).values(
                'is_published', 'content', 'version', 'title', 'effective_date', 'requires_reacceptance',
            ).first()
            if previous and previous['is_published']:
                for field, old in previous.items():
                    if getattr(self, field) != old:
                        raise ValidationError(
                            'A published Seller Agreement cannot be changed. Create a new version instead.'
                        )
        if self.is_published and self.published_at is None:
            self.published_at = timezone.now()
        super().save(*args, **kwargs)

    def delete(self, *args, **kwargs):
        if self.is_published or self.acceptances.exists():
            raise ValidationError('A published Seller Agreement is kept for the record and cannot be deleted.')
        return super().delete(*args, **kwargs)


class SellerAgreementAcceptance(models.Model):
    class Status(models.TextChoices):
        ACCEPTED = 'ACCEPTED', _('Accepted')

    seller = models.ForeignKey(
        'sellers.SellerProfile', on_delete=models.PROTECT, related_name='agreement_acceptances',
    )
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name='seller_agreement_acceptances',
    )
    agreement = models.ForeignKey(SellerAgreement, on_delete=models.PROTECT, related_name='acceptances')
    # Immutable snapshot of exactly what was accepted.
    agreement_version = models.CharField(max_length=20)
    agreement_title = models.CharField(max_length=200)
    agreement_effective_date = models.DateField()
    agreement_text = models.TextField()
    agreement_text_sha256 = models.CharField(max_length=64)
    status = models.CharField(max_length=20, choices=Status.choices, default=Status.ACCEPTED)
    accepted_at = models.DateTimeField(default=timezone.now, db_index=True)
    # The same instant written out in Asia/Manila, e.g. 2026-11-30T09:15:02+08:00.
    accepted_at_manila = models.CharField(max_length=40)
    ip_address = models.GenericIPAddressField(null=True, blank=True)
    user_agent = models.CharField(max_length=300, blank=True, default='')

    class Meta:
        ordering = ['-accepted_at']
        verbose_name = _('Seller Agreement acceptance')
        verbose_name_plural = _('Seller Agreement acceptances')
        constraints = [
            models.UniqueConstraint(fields=['seller', 'agreement'], name='uniq_seller_agreement_acceptance'),
        ]
        indexes = [models.Index(fields=['seller', '-accepted_at'], name='agree_acc_seller_idx')]

    def __str__(self):
        return f'{self.seller} accepted v{self.agreement_version} at {self.accepted_at_manila}'

    def save(self, *args, **kwargs):
        if self.pk and SellerAgreementAcceptance.objects.filter(pk=self.pk).exists():
            raise ValidationError('Agreement acceptance records cannot be changed.')
        super().save(*args, **kwargs)

    def delete(self, *args, **kwargs):
        raise ValidationError('Agreement acceptance records cannot be deleted.')
