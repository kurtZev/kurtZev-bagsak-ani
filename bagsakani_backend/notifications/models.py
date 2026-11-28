from django.db import models
from django.conf import settings
from django.utils.translation import gettext_lazy as _
from config.recommendation_settings import NOTIFICATION_LIMITS


class DeviceToken(models.Model):
    """
    Push notification tokens registered by client devices (Android, iOS, Web).
    Supports multiple devices per user.
    """
    class Platform(models.TextChoices):
        ANDROID = 'android', _('Android')
        IOS = 'ios', _('iOS')
        WEB = 'web', _('Web')

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='device_tokens',
        db_index=True
    )
    token = models.CharField(max_length=500, db_index=True)
    platform = models.CharField(
        max_length=20,
        choices=Platform.choices,
        default=Platform.ANDROID
    )
    device_id = models.CharField(max_length=255, blank=True, null=True)
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Device Token')
        verbose_name_plural = _('Device Tokens')
        indexes = [
            models.Index(fields=['user', 'is_active']),
            models.Index(fields=['token', 'is_active']),
        ]
        unique_together = ('user', 'token')

    def __str__(self):
        status = "active" if self.is_active else "inactive"
        return f"{self.user.email} - {self.platform} [{status}]: {self.token[:12]}..."


class Notification(models.Model):
    """
    Persistent notification model for BagSakAni events:
    orders, chat messages, Bagsak Presyo promotions, product recommendations,
    and seller subscription alerts.
    """
    class NotificationType(models.TextChoices):
        ORDER_CONFIRMED = 'ORDER_CONFIRMED', _('Order Confirmed')
        ORDER_HARVESTED = 'ORDER_HARVESTED', _('Order Harvested')
        ORDER_SHIPPED = 'ORDER_SHIPPED', _('Order Shipped')
        ORDER_OUT_FOR_DELIVERY = 'ORDER_OUT_FOR_DELIVERY', _('Order Out For Delivery')
        ORDER_DELIVERED = 'ORDER_DELIVERED', _('Order Delivered')
        ORDER_CANCELLED = 'ORDER_CANCELLED', _('Order Cancelled')
        NEW_ORDER = 'NEW_ORDER', _('New Order Received')
        NEW_CHAT_MESSAGE = 'NEW_CHAT_MESSAGE', _('New Chat Message')
        NEW_REVIEW = 'NEW_REVIEW', _('New Buyer Review')
        BAGSAK_PRESYO = 'BAGSAK_PRESYO', _('Bagsak Presyo Alert')
        PRODUCT_RECOMMENDATION = 'PRODUCT_RECOMMENDATION', _('Product Recommendation')
        ORDER_UPDATE = 'ORDER_UPDATE', _('Order Status Update')
        SUBSCRIPTION_RENEWAL_REMINDER = 'SUBSCRIPTION_RENEWAL_REMINDER', _('Subscription Renewal Reminder')
        SUBSCRIPTION_RENEWED = 'SUBSCRIPTION_RENEWED', _('Subscription Renewed')
        SUBSCRIPTION_EXPIRED = 'SUBSCRIPTION_EXPIRED', _('Subscription Expired')
        NEW_HARVEST = 'NEW_HARVEST', _('New Harvest Alert')
        LOW_STOCK_REMINDER = 'LOW_STOCK_REMINDER', _('Low Stock Reminder')
        LISTING_EXPIRATION_REMINDER = 'LISTING_EXPIRATION_REMINDER', _('Listing Expiration Reminder')
        SCHEDULED_SALE = 'SCHEDULED_SALE', _('Scheduled Sale')
        PREORDER_AVAILABLE = 'PREORDER_AVAILABLE', _('Pre-order Harvest Available')
        NEW_FOLLOWER = 'NEW_FOLLOWER', _('New Follower')
        SYSTEM = 'SYSTEM', _('System Alert')

    class PushStatus(models.TextChoices):
        PENDING = 'PENDING', _('Pending')
        SENT = 'SENT', _('Sent')
        FAILED = 'FAILED', _('Failed')
        SKIPPED = 'SKIPPED', _('Skipped')

    recipient = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='notifications',
        db_index=True
    )
    title = models.CharField(max_length=255)
    message = models.TextField()
    notification_type = models.CharField(
        max_length=40,
        choices=NotificationType.choices,
        default=NotificationType.PRODUCT_RECOMMENDATION,
        db_index=True
    )
    data = models.JSONField(
        default=dict,
        blank=True,
        help_text=_('Structured payload for client deep-linking')
    )
    product = models.ForeignKey(
        'products.Product',
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='notifications'
    )
    related_order = models.ForeignKey(
        'orders.Order',
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='notifications'
    )
    related_message = models.ForeignKey(
        'chat.Message',
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='notifications'
    )
    event_id = models.CharField(
        max_length=150,
        null=True,
        blank=True,
        db_index=True,
        help_text=_('Idempotency key to prevent duplicate notifications')
    )
    push_status = models.CharField(
        max_length=20,
        choices=PushStatus.choices,
        default=PushStatus.PENDING,
        db_index=True
    )
    distance_km = models.DecimalField(
        max_digits=6,
        decimal_places=2,
        null=True,
        blank=True,
        help_text=_('Calculated distance between product and buyer in km')
    )
    interest_score = models.IntegerField(
        null=True,
        blank=True,
        help_text=_('Calculated buyer interest score (0-100)')
    )
    ranking_score = models.IntegerField(
        null=True,
        blank=True,
        help_text=_('Combined priority ranking score')
    )
    distance_tier = models.CharField(
        max_length=50,
        blank=True,
        default='',
        help_text=_('Distance tier label, e.g. 0–2 km')
    )
    is_read = models.BooleanField(default=False, db_index=True)
    read_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        verbose_name = _('Notification')
        verbose_name_plural = _('Notifications')
        ordering = ['-created_at']
        indexes = [
            models.Index(fields=['recipient', 'is_read', '-created_at']),
            models.Index(fields=['product', 'recipient', '-created_at']),
            models.Index(fields=['event_id', 'recipient']),
        ]

    def __str__(self):
        dist_str = f" ({self.distance_km} km)" if self.distance_km is not None else ""
        return f"{self.recipient.email}: [{self.notification_type}] {self.title}{dist_str}"

    @property
    def body(self):
        return self.message

    @body.setter
    def body(self, value):
        self.message = value

    @property
    def related_product(self):
        return self.product

    @related_product.setter
    def related_product(self, value):
        self.product = value


class NotificationPreference(models.Model):
    """
    Per-user notification settings and category controls.
    Users can toggle non-critical categories.
    """
    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='notification_preference',
        db_index=True
    )
    order_updates_enabled = models.BooleanField(
        default=True,
        help_text=_('Receive notifications for order status updates')
    )
    new_messages_enabled = models.BooleanField(
        default=True,
        help_text=_('Receive notifications for new chat messages')
    )
    new_orders_enabled = models.BooleanField(
        default=True,
        help_text=_('Receive notifications for new customer orders (sellers)')
    )
    bagsak_presyo_enabled = models.BooleanField(
        default=True,
        help_text=_('Receive Bagsak Presyo price drop alerts')
    )
    product_notifications_enabled = models.BooleanField(
        default=True,
        help_text=_('Allow location-first product recommendation notifications')
    )
    subscription_reminders_enabled = models.BooleanField(
        default=True,
        help_text=_('Receive subscription renewal and expiration reminders')
    )
    promotions_enabled = models.BooleanField(
        default=True,
        help_text=_('Receive promotional notifications')
    )

    class Language(models.TextChoices):
        ENGLISH = 'en', _('English')
        FILIPINO = 'fil', _('Filipino')
        HILIGAYNON = 'hil', _('Hiligaynon')

    # The app language chosen in Settings → Language. Push and in-app
    # notification text is written in it; English when never set, so older
    # app versions keep receiving exactly what they did before.
    language = models.CharField(
        max_length=8,
        choices=Language.choices,
        default=Language.ENGLISH,
        help_text=_('Language used for notification text')
    )

    # Rate limiting & Anti-spam
    max_hourly_notifications = models.PositiveIntegerField(
        default=NOTIFICATION_LIMITS['MAX_PER_HOUR'],
        help_text=_('Maximum notifications received per hour')
    )
    max_daily_notifications = models.PositiveIntegerField(
        default=NOTIFICATION_LIMITS['MAX_PER_DAY'],
        help_text=_('Maximum notifications received per day')
    )
    cooldown_minutes = models.PositiveIntegerField(
        default=NOTIFICATION_LIMITS['PRODUCT_COOLDOWN_MINUTES'],
        help_text=_('Cooldown period in minutes between notifications for same product')
    )
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Notification Preference')
        verbose_name_plural = _('Notification Preferences')

    def __str__(self):
        return f"{self.user.email} Preferences"
