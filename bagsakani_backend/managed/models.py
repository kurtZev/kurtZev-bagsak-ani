"""
Managed by SmartPath (owner 2026-12-10): SmartPath staff run a farm's store
for a monthly fee so the farmer can focus on his harvest.

    Post for me   P299/month  staff post and update his products and stock
                              from the photos he sends (up to 30 changes a month)
    Run my store  P799/month  the same, plus orders, buyer messages and
                              deliveries on the Delivery website

BagsakAni and SmartPath are different owners, so the service is OFF until
BagsakAni's super admin switches it on (MarketSettings.managed_service_enabled).

Trust rules (see services.py):
- Never the farmer's password. He turns it on in his own app with consent,
  and can pause it at once. Staff work only on farms that hired us, while the
  month is paid and his consent is on.
- Staff change his store through the SAME API views and serializers he uses
  (services.act_for replays the request as him), so he sees every change live.
  Every change is logged with the staff member's name: "Done by SmartPath
  (name) for you". Every look is logged too ("Who opened your store").
- Some changes wait for his OK: a new listing, a price change of more than
  20%, a promo, cancelling a paid order, a big stock correction.
- Staff never touch his payout account, password, payments, the Seller
  Agreement or deleting anything: those routes are not on the list.
"""
from decimal import Decimal

from django.conf import settings
from django.db import models

from config.storage_backends import get_verification_storage


class Plan(models.TextChoices):
    POST = 'post', 'Post for me'
    RUN = 'run', 'Run my store'


class ManagedStore(models.Model):
    """One farm that hired SmartPath. Consent is the farmer's own switch."""
    seller = models.OneToOneField('sellers.SellerProfile', on_delete=models.PROTECT, related_name='managed_store')
    plan = models.CharField(max_length=8, choices=Plan.choices, default=Plan.POST)
    consent_on = models.BooleanField(default=False, help_text='The farmer lets SmartPath manage his store.')
    consent_at = models.DateTimeField(null=True, blank=True)
    consent_version = models.CharField(max_length=20, blank=True, default='')
    paused_at = models.DateTimeField(null=True, blank=True, help_text='Set when the farmer pressed Pause.')
    stop_at_month_end = models.BooleanField(default=False, help_text='The farmer stopped the service; it runs to '
                                                                      'the end of the paid month.')
    manager = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='managed_stores')
    backup_manager = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                       related_name='managed_stores_backup')
    started_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = 'Managed store'
        permissions = [('managed_store_manager', 'Can work on stores that hired Managed by SmartPath')]

    def __str__(self):
        return f'{self.seller.shop_name} ({self.get_plan_display()})'


class ManagedStoreCharge(models.Model):
    """The monthly fee: one row per subscribed store per month. Never deleted."""

    class Status(models.TextChoices):
        OWED = 'owed', 'Owed'
        PAID = 'paid', 'Paid'
        WAIVED = 'waived', 'Waived'

    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.PROTECT, related_name='managed_charges')
    month = models.DateField(help_text='First day of the month.')
    plan = models.CharField(max_length=8, choices=Plan.choices)
    amount = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal('0.00'))
    status = models.CharField(max_length=8, choices=Status.choices, default=Status.OWED, db_index=True)
    paid_at = models.DateTimeField(null=True, blank=True)
    payment = models.ForeignKey('escrow.Payment', on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='managed_charges')
    note = models.CharField(max_length=255, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-month', 'seller_id']
        constraints = [models.UniqueConstraint(fields=['seller', 'month'], name='managed_charge_once_a_month')]

    def __str__(self):
        return f'{self.seller.shop_name} {self.month:%b %Y} P{self.amount} [{self.status}]'


class ManagedAction(models.Model):
    """What SmartPath did for the farmer, with who and before -> after. Append-only."""
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.PROTECT, related_name='managed_actions')
    actor = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name='+')
    actor_name = models.CharField(max_length=120)
    kind = models.CharField(max_length=40)
    method = models.CharField(max_length=8)
    route = models.CharField(max_length=80)
    path = models.CharField(max_length=255)
    object_id = models.CharField(max_length=40, blank=True, default='')
    summary = models.CharField(max_length=255)
    before = models.JSONField(default=dict, blank=True)
    after = models.JSONField(default=dict, blank=True)
    status_code = models.PositiveSmallIntegerField(default=200)
    approved_by_seller = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        ordering = ['-created_at', '-id']


class ManagedAccess(models.Model):
    """'Who opened your store': one row per staff member per farm per day."""
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.PROTECT, related_name='managed_access')
    actor = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name='+')
    actor_name = models.CharField(max_length=120)
    day = models.DateField()
    first_at = models.DateTimeField()
    last_at = models.DateTimeField()
    count = models.PositiveIntegerField(default=1)
    what = models.CharField(max_length=255, blank=True, default='', help_text='The last thing opened.')

    class Meta:
        ordering = ['-day', '-last_at']
        constraints = [models.UniqueConstraint(fields=['seller', 'actor', 'day'], name='managed_access_once_a_day')]


class ManagedApproval(models.Model):
    """A change that waits for the farmer's OK. Approving replays it as him."""

    class Kind(models.TextChoices):
        NEW_LISTING = 'new_listing', 'New product'
        PRICE_CHANGE = 'price_change', 'Big price change'
        PROMO = 'promo', 'Promo'
        CANCEL_PAID = 'cancel_paid', 'Cancel a paid order'
        STOCK = 'stock', 'Big stock correction'

    class Status(models.TextChoices):
        PENDING = 'pending', 'Waiting for the farmer'
        APPROVED = 'approved', 'Approved and done'
        DECLINED = 'declined', 'Declined'
        FAILED = 'failed', 'Approved, but it could not be done'
        EXPIRED = 'expired', 'No longer possible'

    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.PROTECT, related_name='managed_approvals')
    actor = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name='+')
    actor_name = models.CharField(max_length=120)
    kind = models.CharField(max_length=16, choices=Kind.choices)
    method = models.CharField(max_length=8)
    path = models.CharField(max_length=255)
    data = models.JSONField(default=dict, blank=True)
    photo_ids = models.JSONField(default=list, blank=True)
    summary = models.CharField(max_length=255)
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.PENDING, db_index=True)
    result = models.CharField(max_length=255, blank=True, default='')
    decided_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at']


def _submission_photo_path(instance, filename):
    import os
    import uuid

    ext = os.path.splitext(filename or '')[1].lower()[:8] or '.jpg'
    return f'managed/{uuid.uuid4().hex}{ext}'


class ManagedSubmission(models.Model):
    """'Send to my manager': photos and a note from the farmer, kept private."""

    class Status(models.TextChoices):
        NEW = 'new', 'New'
        DONE = 'done', 'Done'

    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.PROTECT, related_name='managed_submissions')
    note = models.CharField(max_length=500, blank=True, default='')
    status = models.CharField(max_length=6, choices=Status.choices, default=Status.NEW, db_index=True)
    handled_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                   related_name='+')
    handled_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at']


class ManagedSubmissionPhoto(models.Model):
    submission = models.ForeignKey(ManagedSubmission, on_delete=models.CASCADE, related_name='photos')
    image = models.ImageField(upload_to=_submission_photo_path, storage=get_verification_storage)
    created_at = models.DateTimeField(auto_now_add=True)
