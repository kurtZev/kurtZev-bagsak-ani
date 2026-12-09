import os
import uuid
from datetime import timedelta
from decimal import Decimal

from django.core.serializers.json import DjangoJSONEncoder
from django.db import models
from django.conf import settings
from django.utils import timezone
from django.utils.translation import gettext_lazy as _

from config.storage_backends import get_verification_storage

from . import plans


def _legacy_config(plan_id):
    cfg = plans.plan(plan_id)
    return {
        'name': cfg['name'],
        'price': float(cfg['price']),
        'duration_days': cfg['duration_days'],
        'max_products': cfg['max_products'],
        'promo_limit': cfg['promo_limit'],
        'featured_limit': cfg['featured_limit'],
        'badge': cfg['badge'],
        'max_images_per_product': cfg['max_images_per_product'],
        'ai_scan_limit': cfg['ai_scan_limit'],
        'max_locations': cfg['max_locations'],
    }


def _random_name(folder, filename):
    # A random name, so a receipt's storage path can't be guessed from the
    # user, the request id or the file the user picked.
    ext = os.path.splitext(filename or '')[1].lower()[:8]
    return f'{folder}/{uuid.uuid4().hex}{ext}'


def seller_receipt_upload_to(instance, filename):
    return _random_name('subscription_receipts/seller', filename)


def buyer_receipt_upload_to(instance, filename):
    return _random_name('subscription_receipts/buyer', filename)


def payment_qr_upload_to(instance, filename):
    return _random_name('subscription_payment_qr', filename)


class SellerSubscription(models.Model):
    """
    SellerSubscription model managing paid and free tiers for BagSakAni sellers.

    One row per account (not per seller profile), so switching between buyer
    and seller mode, or re-applying as a seller, can never reset the plan,
    the trial or any usage counter.
    """
    class PlanId(models.TextChoices):
        FREE = 'free', _('Free')
        PRO = 'pro', _('Pro')
        PREMIUM = 'premium', _('Premium')

    class Status(models.TextChoices):
        ACTIVE = 'ACTIVE', _('Active')
        EXPIRED = 'EXPIRED', _('Expired')
        CANCELLED = 'CANCELLED', _('Cancelled')

    # Stored plans only; the 14-day trial is derived from the trial dates.
    PLAN_CONFIGS = {
        PlanId.FREE: _legacy_config(plans.FREE),
        PlanId.PRO: _legacy_config(plans.PRO),
        PlanId.PREMIUM: _legacy_config(plans.PREMIUM),
    }

    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='subscription'
    )
    plan_id = models.CharField(
        max_length=20,
        choices=PlanId.choices,
        default=PlanId.FREE,
        db_index=True
    )
    plan_name = models.CharField(max_length=50, default='Free')
    price = models.DecimalField(max_digits=10, decimal_places=2, default=0.00)
    status = models.CharField(
        max_length=20,
        choices=Status.choices,
        default=Status.ACTIVE,
        db_index=True
    )
    start_date = models.DateTimeField(default=timezone.now)
    end_date = models.DateTimeField(null=True, blank=True)

    # Monthly 30-day usage limits
    promotions_used = models.PositiveIntegerField(default=0)
    featured_products_used = models.PositiveIntegerField(default=0)
    usage_period_start = models.DateTimeField(default=timezone.now)

    # The one-time 14-day trial. Set once, by the server, when the account
    # first becomes an approved seller; never cleared (see TrialRedemption).
    trial_started_at = models.DateTimeField(null=True, blank=True)
    trial_ends_at = models.DateTimeField(null=True, blank=True)

    # Extra AI freshness scans on top of the plan's allowance, used only once
    # that allowance is spent. They do not expire with the plan. Granted by an
    # admin today; future AI scan packs (plans.AI_SCAN_PACKS) would add here.
    bonus_ai_scans = models.PositiveIntegerField(
        default=0,
        help_text='Extra AI freshness scans, used after the plan allowance runs out. Never expire.',
    )

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Seller Subscription')
        verbose_name_plural = _('Seller Subscriptions')

    def __str__(self):
        return f"{self.user.email} - {self.plan_name} (₱{self.price}/mo) [{self.status}]"

    def check_and_update_lifecycle(self):
        """
        Checks expiration and 30-day monthly usage resets.
        """
        now = timezone.now()

        # 1. Monthly 30-day usage cycle reset
        if now - self.usage_period_start >= timedelta(days=30):
            self.promotions_used = 0
            self.featured_products_used = 0
            self.usage_period_start = now
            self.save(update_fields=['promotions_used', 'featured_products_used', 'usage_period_start', 'updated_at'])

        # 2. Expiration check for paid plans
        if self.plan_id != self.PlanId.FREE and self.end_date and now > self.end_date:
            self.plan_id = self.PlanId.FREE
            self.plan_name = 'Free'
            self.price = 0.00
            self.status = self.Status.EXPIRED
            self.end_date = None
            self.save(update_fields=['plan_id', 'plan_name', 'price', 'status', 'end_date', 'updated_at'])

    @property
    def is_paid_plan_active(self):
        """
        True only for a paid plan that an administrator activated and that has
        not lapsed. A paid plan always carries an ``end_date``; one without it
        is treated as inactive rather than as never expiring.
        """
        return (
            self.plan_id != self.PlanId.FREE
            and self.status == self.Status.ACTIVE
            and self.end_date is not None
            and self.end_date > timezone.now()
        )

    @property
    def effective_plan_id(self):
        """The *stored* plan that applies right now — Free unless a paid plan is active."""
        return self.plan_id if self.is_paid_plan_active else self.PlanId.FREE

    @property
    def is_trial_active(self):
        return (
            self.trial_started_at is not None
            and self.trial_ends_at is not None
            and self.trial_started_at <= timezone.now() < self.trial_ends_at
        )

    @property
    def current_plan_id(self):
        """
        The plan whose limits apply right now, trial included: an active paid
        plan wins, then an unexpired trial, otherwise Free.
        """
        if not plans.seller_plans_enabled():
            return plans.COMMISSION
        if self.is_paid_plan_active:
            return str(self.plan_id)
        if self.is_trial_active:
            return plans.TRIAL
        return plans.FREE

    @property
    def config(self):
        # Limits follow the *current* plan, so a stale, cancelled or lapsed
        # paid row can never hand out paid limits.
        return plans.plan(self.current_plan_id)

    @property
    def max_products(self):
        return self.config['max_products']

    @property
    def promo_limit(self):
        return self.config['promo_limit']

    @property
    def featured_limit(self):
        return self.config['featured_limit']

    @property
    def seller_badge(self):
        return self.config['badge']

    @property
    def max_images_per_product(self):
        return self.config['max_images_per_product']

    @property
    def ai_scan_limit(self):
        return self.config['ai_scan_limit']

    @property
    def max_locations(self):
        return self.config['max_locations']

    def can_add_product(self, current_count):
        if self.max_products < 0:
            return True
        return current_count < self.max_products

    def can_add_images(self, existing_count, added_count):
        return existing_count + added_count <= self.max_images_per_product

    def upgrade_to(self, plan_id, days=None):
        norm = plan_id.lower()
        if norm not in self.PLAN_CONFIGS:
            norm = self.PlanId.FREE

        cfg = self.PLAN_CONFIGS[norm]
        if days is None:
            days = cfg['duration_days'] or 30
        now = timezone.now()

        self.plan_id = norm
        self.plan_name = cfg['name']
        self.price = cfg['price']
        self.status = self.Status.ACTIVE
        self.start_date = now

        if norm == self.PlanId.FREE:
            self.end_date = None
        else:
            self.end_date = now + timedelta(days=days)

        self.promotions_used = 0
        self.featured_products_used = 0
        self.usage_period_start = now
        self.save()

    def extend_by(self, days=None):
        """
        Renews the currently active paid plan, adding ``days`` on top of the
        remaining term so an early renewal never loses paid-for days.
        """
        if days is None:
            days = self.PLAN_CONFIGS.get(self.plan_id, {}).get('duration_days') or 30
        self.end_date = max(self.end_date or timezone.now(), timezone.now()) + timedelta(days=days)
        self.status = self.Status.ACTIVE
        self.save(update_fields=['end_date', 'status', 'updated_at'])


class SubscriptionRequest(models.Model):
    """
    A seller's request for a paid plan, with the GCash payment made for it.

    Submitting (and paying) creates a PENDING request only. Benefits live on
    :class:`SellerSubscription`, which only changes when an administrator
    approves a request — so submission never equals Pro/Premium access, and an
    active subscriber asking to upgrade or renew keeps their current plan while
    the request is reviewed.

    Two statuses, kept apart on purpose: ``payment_status`` is whether the
    admin found the payment real (PENDING / VERIFIED / REJECTED), ``status`` is
    the approval decision on the request (PENDING / APPROVED / REJECTED).
    """
    class Status(models.TextChoices):
        PENDING = 'PENDING', _('Pending')
        APPROVED = 'APPROVED', _('Approved')
        REJECTED = 'REJECTED', _('Rejected')
        CANCELLED = 'CANCELLED', _('Cancelled')

    class PaymentStatus(models.TextChoices):
        PENDING = 'PENDING', _('Pending verification')
        VERIFIED = 'VERIFIED', _('Verified')
        REJECTED = 'REJECTED', _('Rejected')
        CANCELLED = 'CANCELLED', _('Withdrawn by user')

    PAID_PLAN_CHOICES = [
        (SellerSubscription.PlanId.PRO, _('Pro')),
        (SellerSubscription.PlanId.PREMIUM, _('Premium')),
    ]

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='subscription_requests',
    )
    plan_id = models.CharField(max_length=20, choices=PAID_PLAN_CHOICES, db_index=True)
    price = models.DecimalField(max_digits=10, decimal_places=2, default=0.00)
    duration_days = models.PositiveIntegerField(default=30)
    status = models.CharField(
        max_length=20,
        choices=Status.choices,
        default=Status.PENDING,
        db_index=True,
    )

    # Payment details the seller supplied; verified by the reviewing admin.
    payment_method = models.CharField(max_length=30, blank=True, default='')
    payment_reference = models.CharField(max_length=100, blank=True, default='')
    payment_status = models.CharField(
        max_length=20,
        choices=PaymentStatus.choices,
        default=PaymentStatus.PENDING,
        db_index=True,
    )
    # What the seller says they sent. ``price`` above is what the server
    # expects; the two must match before the request can be approved.
    amount_paid = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    payment_date = models.DateField(null=True, blank=True)
    # Screenshot of the receipt GCash issued. Required when the user submits;
    # blank only on older requests, which an authorized admin may approve with
    # a recorded receipt override. Private bucket: only the owner and admins.
    receipt = models.FileField(
        upload_to=seller_receipt_upload_to,
        storage=get_verification_storage,
        blank=True,
    )
    # Set only by an authorized admin approving without a receipt after
    # verifying the payment in GCash directly; the reason is kept for audit.
    receipt_override = models.BooleanField(default=False)
    receipt_override_reason = models.TextField(blank=True, default='')
    # The account the payment was sent to, frozen at submission so a later
    # change of the GCash account never rewrites a past payment.
    paid_to_account_name = models.CharField(max_length=100, blank=True, default='')
    paid_to_account_number = models.CharField(max_length=20, blank=True, default='')

    submitted_at = models.DateTimeField(default=timezone.now, db_index=True)
    reviewed_at = models.DateTimeField(null=True, blank=True)
    reviewed_by = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='reviewed_subscription_requests',
    )
    rejection_reason = models.TextField(blank=True, default='')

    # The term granted on approval.
    activated_at = models.DateTimeField(null=True, blank=True)
    expires_at = models.DateTimeField(null=True, blank=True)

    admin_note = models.TextField(blank=True, default='')

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-submitted_at', '-id']
        verbose_name = _('Subscription Request')
        verbose_name_plural = _('Subscription Requests')
        permissions = [
            ('approve_without_receipt', 'Can approve subscription payments without a receipt'),
        ]
        constraints = [
            # At most one request awaiting review per user, even under a
            # double-submitted form.
            models.UniqueConstraint(
                fields=['user'],
                condition=models.Q(status='PENDING'),
                name='uniq_pending_subscription_request_per_user',
            ),
        ]

    def __str__(self):
        return f"{self.user.email} - {self.get_plan_id_display()} [{self.status}]"

    @property
    def plan_name(self):
        return SellerSubscription.PLAN_CONFIGS[self.plan_id]['name']

    @property
    def amount_matches(self):
        """True when the amount the seller reported equals the plan price."""
        return self.amount_paid is not None and Decimal(self.amount_paid) == Decimal(self.price)

    @property
    def has_payment_details(self):
        """The reference and amount an admin needs to find the payment in GCash."""
        return bool(self.payment_reference) and self.amount_paid is not None


class TrialRedemption(models.Model):
    """
    The record that an account has had its one 14-day trial.

    Keyed by normalized email as well as by user, and kept (with the user link
    nulled) if the account is deleted, so neither re-applying as a seller,
    switching modes, nor re-registering the same email can start a second
    trial.
    """
    email = models.EmailField(unique=True)
    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='trial_redemption',
    )
    started_at = models.DateTimeField()
    ends_at = models.DateTimeField()
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = _('Trial Redemption')
        verbose_name_plural = _('Trial Redemptions')

    def __str__(self):
        return f"{self.email} trial {self.started_at:%Y-%m-%d} → {self.ends_at:%Y-%m-%d}"


class AIScanUsage(models.Model):
    """
    One AI freshness analysis charged against an account's plan allowance,
    and the result it produced.

    A scan is RESERVED under a row lock before Gemini is called, so parallel
    requests cannot exceed the allowance, then COMPLETED with the result. A
    call that fails before producing a result is marked FAILED, and a photo
    the AI found unusable is marked REJECTED; neither counts. A reservation
    whose request died without finishing stops counting after
    ``entitlements.RESERVATION_TTL`` and is swept to FAILED. Rows are never
    deleted when a plan changes — the history is kept.

    ``request_key`` is the client's idempotency key: a retried request with
    the same key gets the stored result back instead of a second charge.
    """
    class Kind(models.TextChoices):
        PHOTO_SCAN = 'PHOTO_SCAN', _('Photo scan (before publishing)')
        PRODUCT_CHECK = 'PRODUCT_CHECK', _('Saved product check')

    class Status(models.TextChoices):
        RESERVED = 'RESERVED', _('Reserved')
        COMPLETED = 'COMPLETED', _('Completed')
        FAILED = 'FAILED', _('Failed (not counted)')
        REJECTED = 'REJECTED', _('Unusable photo (not counted)')

    class Source(models.TextChoices):
        PLAN = 'PLAN', _('Plan allowance')
        BONUS = 'BONUS', _('Bonus credit')

    COUNTED_STATUSES = (Status.RESERVED, Status.COMPLETED)
    NOT_CHARGED_STATUSES = (Status.FAILED, Status.REJECTED)

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='ai_scan_usages',
    )
    plan_id = models.CharField(max_length=20)
    kind = models.CharField(max_length=20, choices=Kind.choices)
    status = models.CharField(max_length=20, choices=Status.choices, default=Status.RESERVED, db_index=True)
    source = models.CharField(max_length=10, choices=Source.choices, default=Source.PLAN)
    request_key = models.CharField(max_length=64, blank=True, default='')
    product = models.ForeignKey(
        'products.Product',
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='ai_scan_usages',
    )
    # The response the completed scan returned, replayed to a retry with the
    # same request_key.
    response_payload = models.JSONField(null=True, blank=True, encoder=DjangoJSONEncoder)

    freshness_status = models.CharField(max_length=20, blank=True, default='')
    freshness_score = models.PositiveSmallIntegerField(null=True, blank=True)
    confidence = models.FloatField(null=True, blank=True)
    detected_product = models.CharField(max_length=120, blank=True, default='')
    visible_indicators = models.JSONField(default=list, blank=True)
    quality_concerns = models.JSONField(default=list, blank=True)
    # Only ever what the model estimated from the photo, never a verified date.
    ai_estimated_harvest = models.CharField(max_length=120, blank=True, default='')
    model_version = models.CharField(max_length=100, blank=True, default='')

    created_at = models.DateTimeField(default=timezone.now, db_index=True)
    completed_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ['-created_at', '-id']
        verbose_name = _('AI Scan Usage')
        verbose_name_plural = _('AI Scan Usage')
        indexes = [models.Index(fields=['user', 'status', 'created_at'])]
        constraints = [
            # One live (reserved or completed) scan per idempotency key.
            models.UniqueConstraint(
                fields=['user', 'request_key'],
                condition=models.Q(status__in=['RESERVED', 'COMPLETED']) & ~models.Q(request_key=''),
                name='uniq_live_ai_scan_request_key',
            ),
        ]

    def __str__(self):
        return f"{self.user.email} {self.kind} [{self.status}] {self.created_at:%Y-%m-%d %H:%M}"


# ---------------------------------------------------------------------------
# Payment account (shared by every subscription flow)
# ---------------------------------------------------------------------------

class SubscriptionPaymentAccount(models.Model):
    """
    The GCash account subscribers send their payment to.

    A single row (pk=1) edited by administrators in the Django admin, so the
    number shown in the app always comes from the backend and can be changed
    without a new app build. Each payment keeps its own copy of the account it
    was sent to, so changing this row never rewrites past payments.
    """
    SINGLETON_PK = 1
    QR_MAX_MB = 2

    provider = models.CharField(max_length=30, default='GCash')
    account_name = models.CharField('GCash account name', max_length=100)
    account_number = models.CharField(
        'GCash mobile number',
        max_length=20,
        help_text='GCash mobile number, e.g. 09171234567.',
    )
    # Public on purpose: it is shown to every subscriber, like the number.
    qr_code = models.ImageField(
        'GCash QR code',
        upload_to=payment_qr_upload_to,
        blank=True,
        help_text=f'Optional. The GCash "Receive money" QR image (JPG, PNG or WEBP, under {QR_MAX_MB}MB).',
    )
    instructions = models.TextField(
        'Payment instructions',
        blank=True,
        default='',
        help_text='Optional extra payment instructions shown to the subscriber.',
    )
    is_active = models.BooleanField(
        'Manual GCash payments enabled',
        default=True,
        help_text='Untick to stop accepting subscription payments (new requests are refused).',
    )
    updated_by = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='+',
    )
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Subscription Payment Settings')
        verbose_name_plural = _('Subscription Payment Settings')

    def __str__(self):
        return f"{self.provider}: {self.account_name} ({self.account_number})"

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

        # Only a newly chosen file is checked; the stored one passed already.
        qr = self.qr_code
        if qr and not getattr(qr, '_committed', True):
            try:
                validate_image_upload(qr.file, max_mb=self.QR_MAX_MB, field_label='GCash QR code',
                                      strip_metadata=False)
            except DRFValidationError as exc:
                raise ValidationError({'qr_code': [str(msg) for msg in exc.detail]})

    def save(self, *args, **kwargs):
        self.pk = self.SINGLETON_PK
        super().save(*args, **kwargs)

    @classmethod
    def current(cls):
        """The account to pay into, or ``None`` when none is configured or it is switched off."""
        return (
            cls.objects.filter(pk=cls.SINGLETON_PK, is_active=True)
            .exclude(account_number='')
            .exclude(account_name='')
            .first()
        )


# ---------------------------------------------------------------------------
# Buyer subscriptions
#
# Kept apart from SellerSubscription on purpose: a user switching between
# buyer and seller mode is one Django User with one row of each, so neither
# plan, term nor usage counter can ever overwrite the other.
# ---------------------------------------------------------------------------

class BuyerPlan(models.Model):
    """
    A plan buyers can hold, configured by administrators.

    Benefits are the admin's own wording, one per line - the app shows exactly
    these and nothing else. A plan priced at 0 is the default Free plan and
    is never "subscribed" to.
    """
    code = models.SlugField(max_length=30, unique=True)
    name = models.CharField(max_length=50)
    description = models.CharField(max_length=200, blank=True, default='')
    price = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    duration_days = models.PositiveIntegerField(
        default=30,
        help_text='Length of one paid term in days. Ignored for a free plan.',
    )
    benefits = models.TextField(blank=True, default='', help_text='One benefit per line.')
    badge = models.CharField(
        max_length=40,
        blank=True,
        default='',
        help_text='Badge shown to the buyer while this plan is active, e.g. "Premium Buyer".',
    )
    is_active = models.BooleanField(
        default=True,
        help_text='Only active plans are offered in the app.',
    )
    sort_order = models.PositiveSmallIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['sort_order', 'price', 'id']
        verbose_name = _('Buyer Plan')
        verbose_name_plural = _('Buyer Plans')

    def __str__(self):
        return f"{self.name} (PHP {self.price})"

    @property
    def is_free(self):
        return self.price is None or self.price <= 0

    @property
    def benefit_list(self):
        return [line.strip() for line in (self.benefits or '').splitlines() if line.strip()]

    def clean(self):
        from django.core.exceptions import ValidationError

        if self.price is not None and self.price < 0:
            raise ValidationError({'price': 'Price cannot be negative.'})
        if not self.is_free and not self.duration_days:
            raise ValidationError({'duration_days': 'A paid plan needs a term of at least 1 day.'})


class BuyerSubscription(models.Model):
    """
    The paid buyer plan an account holds. Created and changed only by an
    administrator approving a :class:`BuyerSubscriptionRequest`.
    """
    class Status(models.TextChoices):
        ACTIVE = 'ACTIVE', _('Active')
        EXPIRED = 'EXPIRED', _('Expired')
        CANCELLED = 'CANCELLED', _('Cancelled')

    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='buyer_subscription',
    )
    plan = models.ForeignKey(BuyerPlan, on_delete=models.PROTECT, related_name='subscriptions')
    price = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    status = models.CharField(max_length=20, choices=Status.choices, default=Status.ACTIVE, db_index=True)
    start_date = models.DateTimeField(default=timezone.now)
    end_date = models.DateTimeField()
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Buyer Subscription')
        verbose_name_plural = _('Buyer Subscriptions')

    def __str__(self):
        return f"{self.user.email} - {self.plan.name} [{self.status}]"

    @property
    def is_active(self):
        return self.status == self.Status.ACTIVE and self.end_date is not None and self.end_date > timezone.now()

    def check_and_update_lifecycle(self):
        """Persists EXPIRED once the term has passed. Access never waits for this."""
        if self.status == self.Status.ACTIVE and self.end_date is not None and self.end_date <= timezone.now():
            self.status = self.Status.EXPIRED
            self.save(update_fields=['status', 'updated_at'])


class BuyerSubscriptionRequest(models.Model):
    """
    A buyer's paid-plan request with the GCash receipt they uploaded.

    Submitting grants nothing: only an administrator approving it activates
    the plan, and the backend computes the term from the snapshot below.
    """
    class Status(models.TextChoices):
        PENDING = 'PENDING', _('Pending')
        APPROVED = 'APPROVED', _('Approved')
        REJECTED = 'REJECTED', _('Rejected')
        CANCELLED = 'CANCELLED', _('Cancelled')

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='buyer_subscription_requests',
    )
    plan = models.ForeignKey(BuyerPlan, on_delete=models.PROTECT, related_name='requests')

    # What the buyer agreed to pay for, frozen at submission so a later price
    # or term change by the admin never alters a request already paid.
    plan_name = models.CharField(max_length=50)
    price = models.DecimalField(max_digits=10, decimal_places=2)
    duration_days = models.PositiveIntegerField()

    status = models.CharField(max_length=20, choices=Status.choices, default=Status.PENDING, db_index=True)

    payment_method = models.CharField(max_length=30, default='GCASH')
    payment_reference = models.CharField(max_length=100, blank=True, default='')
    # Private bucket: only reachable through short-lived signed URLs.
    receipt = models.FileField(
        upload_to=buyer_receipt_upload_to,
        storage=get_verification_storage,
    )
    paid_to_account_name = models.CharField(max_length=100, blank=True, default='')
    paid_to_account_number = models.CharField(max_length=20, blank=True, default='')

    submitted_at = models.DateTimeField(default=timezone.now, db_index=True)
    reviewed_at = models.DateTimeField(null=True, blank=True)
    reviewed_by = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='reviewed_buyer_subscription_requests',
    )
    rejection_reason = models.TextField(blank=True, default='')
    activated_at = models.DateTimeField(null=True, blank=True)
    expires_at = models.DateTimeField(null=True, blank=True)
    admin_note = models.TextField(blank=True, default='')

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-submitted_at', '-id']
        verbose_name = _('Buyer Subscription Request')
        verbose_name_plural = _('Buyer Subscription Requests')
        constraints = [
            # At most one request awaiting review per buyer, even under a
            # double-submitted form.
            models.UniqueConstraint(
                fields=['user'],
                condition=models.Q(status='PENDING'),
                name='uniq_pending_buyer_subscription_request_per_user',
            ),
        ]

    def __str__(self):
        return f"{self.user.email} - {self.plan_name} [{self.status}]"
