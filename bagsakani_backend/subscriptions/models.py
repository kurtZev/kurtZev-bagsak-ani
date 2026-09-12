from datetime import timedelta
from django.db import models
from django.conf import settings
from django.utils import timezone
from django.utils.translation import gettext_lazy as _


class SellerSubscription(models.Model):
    """
    SellerSubscription model managing paid and free tiers for BagSakAni sellers.
    """
    class PlanId(models.TextChoices):
        FREE = 'free', _('Free')
        PRO = 'pro', _('Pro')
        PREMIUM = 'premium', _('Premium')

    class Status(models.TextChoices):
        ACTIVE = 'ACTIVE', _('Active')
        EXPIRED = 'EXPIRED', _('Expired')
        CANCELLED = 'CANCELLED', _('Cancelled')

    PLAN_CONFIGS = {
        PlanId.FREE: {
            'name': 'Free',
            'price': 0.00,
            'max_products': 10,
            'promo_limit': 0,
            'featured_limit': 0,
            'badge': 'Free Seller',
            'max_images_per_product': 3,
        },
        PlanId.PRO: {
            'name': 'Pro',
            'price': 99.00,
            'max_products': 50,
            'promo_limit': 1,
            'featured_limit': 1,
            'badge': '🌿 Pro Seller',
            'max_images_per_product': 10,
        },
        PlanId.PREMIUM: {
            'name': 'Premium',
            'price': 199.00,
            'max_products': -1,  # Unlimited
            'promo_limit': 3,
            'featured_limit': 3,
            'badge': '⭐ Premium Seller',
            'max_images_per_product': 20,
        },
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
    def config(self):
        return self.PLAN_CONFIGS.get(self.plan_id, self.PLAN_CONFIGS[self.PlanId.FREE])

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

    def can_add_product(self, current_count):
        if self.max_products < 0:
            return True
        return current_count < self.max_products

    def can_add_images(self, existing_count, added_count):
        return existing_count + added_count <= self.max_images_per_product

    def can_promote(self):
        return self.promotions_used < self.promo_limit

    def can_feature(self):
        return self.featured_products_used < self.featured_limit

    def use_promotion(self):
        if self.can_promote():
            self.promotions_used += 1
            self.save(update_fields=['promotions_used', 'updated_at'])
            return True
        return False

    def use_featured(self):
        if self.can_feature():
            self.featured_products_used += 1
            self.save(update_fields=['featured_products_used', 'updated_at'])
            return True
        return False

    def upgrade_to(self, plan_id, days=30):
        norm = plan_id.lower()
        if norm not in self.PLAN_CONFIGS:
            norm = self.PlanId.FREE

        cfg = self.PLAN_CONFIGS[norm]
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
