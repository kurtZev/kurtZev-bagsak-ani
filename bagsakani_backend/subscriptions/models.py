from datetime import timedelta
from django.db import models
from django.conf import settings
from django.utils import timezone
from django.utils.translation import gettext_lazy as _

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
    A seller's request for a paid plan.

    Submitting (and paying) creates a PENDING request only. Benefits live on
    :class:`SellerSubscription`, which only changes when an administrator
    approves a request — so submission never equals Pro/Premium access, and an
    active subscriber asking to upgrade or renew keeps their current plan while
    the request is reviewed.
    """
    class Status(models.TextChoices):
        PENDING = 'PENDING', _('Pending')
        APPROVED = 'APPROVED', _('Approved')
        REJECTED = 'REJECTED', _('Rejected')
        CANCELLED = 'CANCELLED', _('Cancelled')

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
    call that fails before producing a result is marked FAILED and does not
    count. Rows are never deleted when a plan changes — the history is kept.
    """
    class Kind(models.TextChoices):
        PHOTO_SCAN = 'PHOTO_SCAN', _('Photo scan (before publishing)')
        PRODUCT_CHECK = 'PRODUCT_CHECK', _('Saved product check')

    class Status(models.TextChoices):
        RESERVED = 'RESERVED', _('Reserved')
        COMPLETED = 'COMPLETED', _('Completed')
        FAILED = 'FAILED', _('Failed (not counted)')

    COUNTED_STATUSES = (Status.RESERVED, Status.COMPLETED)

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='ai_scan_usages',
    )
    plan_id = models.CharField(max_length=20)
    kind = models.CharField(max_length=20, choices=Kind.choices)
    status = models.CharField(max_length=20, choices=Status.choices, default=Status.RESERVED, db_index=True)
    product = models.ForeignKey(
        'products.Product',
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='ai_scan_usages',
    )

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

    def __str__(self):
        return f"{self.user.email} {self.kind} [{self.status}] {self.created_at:%Y-%m-%d %H:%M}"
