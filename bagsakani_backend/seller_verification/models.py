"""
Seller identity verification: government ID (ID Analyzer), selfie face match
and liveness (ID Analyzer), mobile number (SMS code), then an admin decision.

One row per attempt. A seller who is asked to resubmit starts a new row; the
old one keeps its status, results and review, and every change is also
written to SellerVerificationEvent, so the audit trail is never overwritten.

Kept on purpose: provider references and results, the warning codes, the name
and birth date read from the ID (encrypted), the last four characters of the
ID number plus a keyed hash of it (to spot one ID used by two accounts), and
the mobile number (encrypted). Not kept: the ID number itself, the selfie,
the back of the ID, or any provider response body. The front of the ID is
held in the private bucket only until the selfie has been compared with it.
"""
from django.conf import settings
from django.db import models
from django.db.models import Q
from django.utils.translation import gettext_lazy as _

from config.storage_backends import get_verification_storage

from .documents import DOCUMENT_TYPE_CHOICES
from .fields import EncryptedTextField

REVIEW_PERMISSION = 'seller_verification.review_sellerverification'


class SellerVerification(models.Model):

    class Status(models.TextChoices):
        # No row exists yet; reported by the API, never stored.
        NOT_STARTED = 'NOT_STARTED', _('Not started')
        IN_PROGRESS = 'IN_PROGRESS', _('In progress')
        PENDING_ADMIN_REVIEW = 'PENDING_ADMIN_REVIEW', _('Pending admin review')
        RESUBMISSION_REQUIRED = 'RESUBMISSION_REQUIRED', _('Resubmission required')
        APPROVED = 'APPROVED', _('Approved')
        REJECTED = 'REJECTED', _('Rejected')

    class Step(models.TextChoices):
        DOCUMENT = 'DOCUMENT', _('Government ID')
        SELFIE = 'SELFIE', _('Selfie')
        MOBILE = 'MOBILE', _('Mobile number')
        REVIEW = 'REVIEW', _('Submitted for review')

    class DocumentOutcome(models.TextChoices):
        PASSED = 'PASSED', _('Passed')
        REVIEW = 'REVIEW', _('Provider asks for manual review')
        RETAKE = 'RETAKE', _('Photo unclear, retake')
        UNSUPPORTED = 'UNSUPPORTED', _('Unsupported document')
        EXPIRED = 'EXPIRED', _('Expired document')
        FAILED = 'FAILED', _('Failed verification')

    class SelfieOutcome(models.TextChoices):
        PASSED = 'PASSED', _('Passed')
        REVIEW = 'REVIEW', _('Provider asks for manual review')
        RETAKE_SELFIE = 'RETAKE_SELFIE', _('Selfie unclear, retake')
        RETAKE_DOCUMENT = 'RETAKE_DOCUMENT', _('Face on ID unreadable, retake ID')
        FACE_MISMATCH = 'FACE_MISMATCH', _('Face does not match the ID')
        LIVENESS_FAILED = 'LIVENESS_FAILED', _('Liveness check failed')
        FAILED = 'FAILED', _('Failed verification')

    # Statuses a user can have only one of at a time.
    OPEN_STATUSES = (Status.IN_PROGRESS, Status.PENDING_ADMIN_REVIEW)

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='seller_verifications',
    )
    seller = models.ForeignKey(
        'sellers.SellerProfile', on_delete=models.CASCADE, related_name='identity_verifications',
    )
    status = models.CharField(max_length=24, choices=Status.choices, default=Status.IN_PROGRESS, db_index=True)
    current_step = models.CharField(max_length=10, choices=Step.choices, default=Step.DOCUMENT)

    # ── Government ID ─────────────────────────────────────────────────────
    document_type = models.CharField(max_length=32, choices=DOCUMENT_TYPE_CHOICES, blank=True, default='')
    # As reported by ID Analyzer: ISO alpha-2 country and type letter.
    document_country = models.CharField(max_length=2, blank=True, default='')
    provider_document_type = models.CharField(max_length=2, blank=True, default='')
    id_name = EncryptedTextField(blank=True, default='')
    # YYYY-MM-DD, encrypted.
    id_date_of_birth = EncryptedTextField(blank=True, default='')
    id_number_last4 = models.CharField(max_length=4, blank=True, default='')
    # Keyed hash (country, type, number): finds the same ID on another account.
    id_number_hash = models.CharField(max_length=64, blank=True, default='', db_index=True)
    document_outcome = models.CharField(max_length=16, choices=DocumentOutcome.choices, blank=True, default='')
    # Kept apart on purpose: reading the text is not proof the ID is genuine.
    document_ocr_succeeded = models.BooleanField(default=False)
    document_supported = models.BooleanField(null=True, blank=True)
    document_authenticity_passed = models.BooleanField(null=True, blank=True)
    document_verified = models.BooleanField(default=False)
    document_review_required = models.BooleanField(default=False)
    document_warnings = models.JSONField(default=list, blank=True)
    document_attempts = models.PositiveSmallIntegerField(default=0)
    # The ID Analyzer transaction id of the accepted document check.
    id_analyzer_reference = models.CharField(max_length=64, blank=True, default='')
    # Temporary: the ID front, until the selfie has been compared with it.
    document_image = models.FileField(
        upload_to='seller_identity_tmp/', storage=get_verification_storage, blank=True, null=True,
    )
    document_image_uploaded_at = models.DateTimeField(null=True, blank=True, db_index=True)

    # ── Selfie ────────────────────────────────────────────────────────────
    selfie_outcome = models.CharField(max_length=16, choices=SelfieOutcome.choices, blank=True, default='')
    face_match_verified = models.BooleanField(default=False)
    liveness_verified = models.BooleanField(default=False)
    face_match_score = models.FloatField(null=True, blank=True)
    selfie_review_required = models.BooleanField(default=False)
    selfie_warnings = models.JSONField(default=list, blank=True)
    selfie_attempts = models.PositiveSmallIntegerField(default=0)
    selfie_reference = models.CharField(max_length=64, blank=True, default='')
    # The latest provider decisions, e.g. "document:accept selfie:review".
    provider_status = models.CharField(max_length=64, blank=True, default='')

    # ── Mobile number ─────────────────────────────────────────────────────
    # E.164 (+639XXXXXXXXX), encrypted. Proves control of the number only,
    # never that the seller owns the SIM or the ID.
    mobile_number = EncryptedTextField(blank=True, default='')
    mobile_number_last4 = models.CharField(max_length=4, blank=True, default='')
    mobile_number_hash = models.CharField(max_length=64, blank=True, default='', db_index=True)
    mobile_verified = models.BooleanField(default=False)
    mobile_verified_at = models.DateTimeField(null=True, blank=True)
    # Keyed hash of the current code; the code itself is never stored.
    otp_hash = models.CharField(max_length=128, blank=True, default='')
    otp_sent_at = models.DateTimeField(null=True, blank=True)
    otp_expires_at = models.DateTimeField(null=True, blank=True)
    otp_attempts = models.PositiveSmallIntegerField(default=0)
    otp_send_count = models.PositiveSmallIntegerField(default=0)

    # ── Review ────────────────────────────────────────────────────────────
    # Another account was verified (or is pending) with this ID or number.
    # A prompt for the reviewer, never an automatic decision.
    possible_duplicate = models.BooleanField(default=False, db_index=True)
    admin_notes = models.TextField(blank=True, default='', help_text=_('Internal; never shown to the seller.'))
    # Shown to the seller.
    rejection_reason = models.TextField(blank=True, default='')
    submitted_at = models.DateTimeField(null=True, blank=True)
    reviewed_at = models.DateTimeField(null=True, blank=True)
    reviewed_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='reviewed_seller_verifications',
    )

    # Set while a provider call for this row is running, so a double tap or a
    # second device cannot submit the same step twice at once.
    processing_step = models.CharField(max_length=10, blank=True, default='')
    processing_started_at = models.DateTimeField(null=True, blank=True)

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Seller identity verification')
        verbose_name_plural = _('Seller identity verifications')
        ordering = ['-created_at', '-id']
        constraints = [
            models.UniqueConstraint(
                fields=['user'],
                condition=Q(status__in=['IN_PROGRESS', 'PENDING_ADMIN_REVIEW']),
                name='one_open_seller_verification_per_user',
            ),
        ]
        permissions = [
            ('review_sellerverification', 'Can approve, reject or request resubmission of seller verifications'),
        ]

    def __str__(self):
        return f'Seller verification #{self.pk} ({self.user.email}) [{self.status}]'

    @property
    def mobile_number_masked(self):
        if not self.mobile_number_last4:
            return ''
        return f'+63 9•• ••• {self.mobile_number_last4}'

    @property
    def document_type_label(self):
        return self.get_document_type_display() if self.document_type else ''


class SellerVerificationEvent(models.Model):
    """Append-only audit trail of every step and decision."""

    class Action(models.TextChoices):
        STARTED = 'STARTED', _('Started')
        RESTARTED = 'RESTARTED', _('Restarted by the seller')
        DOCUMENT_CHECKED = 'DOCUMENT_CHECKED', _('ID checked')
        SELFIE_CHECKED = 'SELFIE_CHECKED', _('Selfie checked')
        MOBILE_CODE_SENT = 'MOBILE_CODE_SENT', _('Mobile code sent')
        MOBILE_CODE_FAILED = 'MOBILE_CODE_FAILED', _('Wrong mobile code')
        MOBILE_VERIFIED = 'MOBILE_VERIFIED', _('Mobile number verified')
        SUBMITTED = 'SUBMITTED', _('Submitted for admin review')
        IMAGE_PURGED = 'IMAGE_PURGED', _('Temporary ID photo deleted')
        APPROVED = 'APPROVED', _('Approved')
        REJECTED = 'REJECTED', _('Rejected')
        RESUBMISSION_REQUESTED = 'RESUBMISSION_REQUESTED', _('Resubmission requested')

    verification = models.ForeignKey(SellerVerification, on_delete=models.CASCADE, related_name='events')
    actor = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+',
    )
    action = models.CharField(max_length=24, choices=Action.choices)
    previous_status = models.CharField(max_length=24, blank=True, default='')
    new_status = models.CharField(max_length=24, blank=True, default='')
    reason = models.TextField(blank=True, default='')
    provider_reference = models.CharField(max_length=64, blank=True, default='')
    # Outcomes and warning codes only; never names, numbers or images.
    details = models.JSONField(default=dict, blank=True)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        verbose_name = _('Seller verification event')
        verbose_name_plural = _('Seller verification events')
        ordering = ['created_at', 'id']

    def __str__(self):
        return f'{self.get_action_display()} #{self.verification_id}'
