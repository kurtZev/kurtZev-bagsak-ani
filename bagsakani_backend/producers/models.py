"""
Producer verification: is this seller really a farmer, fisherfolk or
livestock raiser?

Who checks:
- The Municipal Agriculture Office (MAO) of the producer's town, through the
  /mao/ portal. Each MAO sees only its own municipality.
- The BagsakAni super admin, through /ops/producers/, as the backup when the
  town has no MAO on the platform, when the MAO has not acted within the SLA,
  or when the MAO sends a case up. The super admin can act on any case.

What they check against:
- The official list (RegistryEntry): RSBSA for farmers, FishR / BoatR for
  fisherfolk, co-op rosters. Uploaded per municipality as CSV.
  DATA PRIVACY: these lists are personal data held by the LGU / DA. Uploading
  one needs a data-sharing agreement with the LGU or DA under the Data Privacy
  Act (RA 10173). The list is never exposed through the mobile app API; only
  the town's MAO and the super admin can see it.

Not on the list but a real producer: PROVISIONAL. Needs a barangay
certification, a co-op / association endorsement, or an MAO field visit.
Provisional sellers sell with limits and must show an RSBSA / FishR number
before the deadline (ProducerSettings.provisional_days).

A decision drives SellerProfile.status (see producers.services), so every
existing "approved seller" check in the app is the selling gate.
"""
from django.conf import settings
from django.db import models
from django.db.models import Q
from django.utils.translation import gettext_lazy as _

from config.storage_backends import get_verification_storage
from seller_verification.fields import EncryptedTextField


class Sector(models.TextChoices):
    CROPS = 'CROPS', _('Crops')
    FISHERIES = 'FISHERIES', _('Fish and seafood')
    LIVESTOCK = 'LIVESTOCK', _('Livestock and poultry')


class Municipality(models.Model):

    class Kind(models.TextChoices):
        MUNICIPALITY = 'MUNICIPALITY', _('Municipality')
        COMPONENT_CITY = 'COMPONENT_CITY', _('Component city')
        HUC = 'HUC', _('Highly urbanized city')

    name = models.CharField(max_length=120)
    province = models.CharField(max_length=80)
    region = models.CharField(max_length=80, default='Western Visayas')
    kind = models.CharField(max_length=16, choices=Kind.choices, default=Kind.MUNICIPALITY)
    psgc_code = models.CharField(max_length=10, blank=True, default='')
    # Open for producers to apply and sell.
    is_active = models.BooleanField(default=False, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['province', 'name']
        verbose_name_plural = 'Municipalities'
        constraints = [
            models.UniqueConstraint(fields=['name', 'province'], name='producers_municipality_unique_name'),
        ]

    def __str__(self):
        return f'{self.name}, {self.province}'

    @property
    def has_active_mao(self):
        return self.mao_staff.filter(is_active=True, user__is_active=True).exists()


class MAOStaff(models.Model):

    class Role(models.TextChoices):
        HEAD = 'HEAD', _('Municipal Agriculturist (head)')
        OFFICER = 'OFFICER', _('Agriculture officer / technician')

    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='mao_memberships')
    municipality = models.ForeignKey(Municipality, on_delete=models.CASCADE, related_name='mao_staff')
    role = models.CharField(max_length=8, choices=Role.choices, default=Role.OFFICER)
    is_active = models.BooleanField(default=True, db_index=True)
    invited_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+',
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = 'MAO staff member'
        verbose_name_plural = 'MAO staff'
        constraints = [
            # One active office per person: the portal is scoped by it.
            models.UniqueConstraint(
                fields=['user'], condition=Q(is_active=True), name='producers_one_active_mao_membership',
            ),
        ]

    def __str__(self):
        return f'{self.user.email} @ {self.municipality}'


class RegistryType(models.TextChoices):
    RSBSA = 'RSBSA', _('RSBSA (farmers)')
    FISHR = 'FISHR', _('FishR (fisherfolk)')
    BOATR = 'BOATR', _('BoatR (fishing boats)')
    COOP_ROSTER = 'COOP_ROSTER', _('Co-op / association roster')
    OTHER = 'OTHER', _('Other official list')


class RegistryImport(models.Model):

    class Source(models.TextChoices):
        MAO_UPLOAD = 'MAO_UPLOAD', _('Uploaded by the MAO')
        SUPER_ADMIN = 'SUPER_ADMIN', _('Uploaded by BagsakAni admin')
        DA_FILE = 'DA_FILE', _('File from DA')

    municipality = models.ForeignKey(Municipality, on_delete=models.CASCADE, related_name='registry_imports')
    registry_type = models.CharField(max_length=12, choices=RegistryType.choices)
    source = models.CharField(max_length=12, choices=Source.choices)
    filename = models.CharField(max_length=255, blank=True, default='')
    uploaded_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, related_name='+')
    rows_total = models.PositiveIntegerField(default=0)
    rows_created = models.PositiveIntegerField(default=0)
    rows_updated = models.PositiveIntegerField(default=0)
    rows_unchanged = models.PositiveIntegerField(default=0)
    errors = models.JSONField(default=list, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at']


class RegistryEntry(models.Model):
    """One row of an official list. Never served to the mobile app."""

    municipality = models.ForeignKey(Municipality, on_delete=models.CASCADE, related_name='registry_entries')
    registry_type = models.CharField(max_length=12, choices=RegistryType.choices, db_index=True)
    # Normalised (upper case, letters and digits only). Kept in full because
    # the MAO works with it; the hash is what lookups use.
    reference_number = models.CharField(max_length=64)
    reference_hash = models.CharField(max_length=64, db_index=True)
    full_name = models.CharField(max_length=255)
    name_key = models.CharField(max_length=255, db_index=True)
    birth_date = models.DateField(null=True, blank=True)
    barangay = models.CharField(max_length=120, blank=True, default='')
    sectors = models.JSONField(default=list, blank=True)
    source = models.CharField(max_length=12, choices=RegistryImport.Source.choices)
    import_batch = models.ForeignKey(RegistryImport, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['municipality', 'name_key']
        verbose_name_plural = 'Registry entries'
        constraints = [
            models.UniqueConstraint(
                fields=['municipality', 'registry_type', 'reference_hash'], name='producers_registry_entry_unique',
            ),
        ]

    def __str__(self):
        return f'{self.registry_type} {self.reference_number} {self.full_name}'


class ProducerSettings(models.Model):
    """Single row (pk=1), edited by the super admin."""

    sla_working_days = models.PositiveSmallIntegerField(
        default=3, help_text='MAO working days before a waiting case goes to the BagsakAni admin.',
    )
    provisional_days = models.PositiveSmallIntegerField(
        default=90, help_text='Days a provisional producer has to show an RSBSA / FishR number.',
    )
    provisional_max_listings = models.PositiveSmallIntegerField(
        default=5, help_text='Active listings a provisional producer may have.',
    )
    provisional_max_order_value = models.DecimalField(
        max_digits=10, decimal_places=2, default=5000,
        help_text='Largest order value (pesos) a provisional producer may receive in one order.',
    )
    updated_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name_plural = 'Producer settings'

    @classmethod
    def get(cls):
        obj, _ = cls.objects.get_or_create(pk=1)
        return obj


def producer_photo_path(instance, filename):
    # The extension comes from the validated upload; the name never from the user.
    import os
    import uuid
    ext = os.path.splitext(filename)[1].lower() or '.jpg'
    return f'producer_verification/{instance.user_id}/{uuid.uuid4().hex}{ext}'


class ProducerVerification(models.Model):

    class IdType(models.TextChoices):
        RSBSA = 'RSBSA', _('RSBSA number (farmer)')
        FISHR = 'FISHR', _('FishR number (fisherfolk)')
        COOP_MEMBER = 'COOP_MEMBER', _('Co-op / association member')
        BARANGAY_CERT = 'BARANGAY_CERT', _('Barangay certification')
        MAO_CERT = 'MAO_CERT', _('Certification from the MAO')
        OTHER_GOV_ID = 'OTHER_GOV_ID', _('Other government ID')

    class Status(models.TextChoices):
        SUBMITTED = 'SUBMITTED', _('Submitted')
        IN_REVIEW = 'IN_REVIEW', _('Being checked')
        FIELD_VISIT = 'FIELD_VISIT', _('Farm visit scheduled')
        NEEDS_MORE = 'NEEDS_MORE', _('More information needed')
        VERIFIED = 'VERIFIED', _('Verified')
        PROVISIONAL = 'PROVISIONAL', _('Provisionally verified')
        REJECTED = 'REJECTED', _('Not approved')
        EXPIRED = 'EXPIRED', _('Provisional period ended')

    class Route(models.TextChoices):
        MAO = 'MAO', _('Municipal Agriculture Office')
        ADMIN = 'ADMIN', _('BagsakAni admin (backup)')

    class EscalationReason(models.TextChoices):
        NO_MAO = 'NO_MAO', _('The town has no MAO on BagsakAni yet')
        SLA = 'SLA', _('The MAO did not act in time')
        MAO_REQUEST = 'MAO_REQUEST', _('The MAO sent it to the admin')

    class RegistryMatch(models.TextChoices):
        EXACT = 'EXACT', _('Number and name match the official list')
        NUMBER_ONLY = 'NUMBER_ONLY', _('Number is on the list, name differs')
        NAME_ONLY = 'NAME_ONLY', _('Name is on the list, number differs or missing')
        NONE = 'NONE', _('Not on the official list')

    class Endorsement(models.TextChoices):
        BARANGAY_CERT = 'BARANGAY_CERT', _('Barangay certification')
        COOP_ENDORSEMENT = 'COOP_ENDORSEMENT', _('Co-op / association endorsement')

    OPEN_STATUSES = (Status.SUBMITTED, Status.IN_REVIEW, Status.FIELD_VISIT)
    CLEARED_STATUSES = (Status.VERIFIED, Status.PROVISIONAL)
    # ID types that can be fully VERIFIED; the rest can only be PROVISIONAL.
    REGISTRY_ID_TYPES = (IdType.RSBSA, IdType.FISHR, IdType.MAO_CERT)

    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='producer_verifications')
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.CASCADE, related_name='producer_verifications')
    sectors = models.JSONField(default=list)
    id_type = models.CharField(max_length=16, choices=IdType.choices)
    reference_number = EncryptedTextField(blank=True, default='')
    reference_last4 = models.CharField(max_length=4, blank=True, default='')
    reference_hash = models.CharField(max_length=64, blank=True, default='', db_index=True)
    full_name = models.CharField(max_length=255)
    birth_date = models.DateField(null=True, blank=True)
    municipality = models.ForeignKey(Municipality, on_delete=models.PROTECT, related_name='producer_verifications')
    barangay = models.CharField(max_length=120)

    id_photo = models.FileField(upload_to=producer_photo_path, storage=get_verification_storage, blank=True, null=True)
    place_photo = models.FileField(upload_to=producer_photo_path, storage=get_verification_storage, blank=True, null=True)
    place_latitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    place_longitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    place_photo_taken_at = models.DateTimeField(null=True, blank=True)
    endorsement_type = models.CharField(max_length=16, choices=Endorsement.choices, blank=True, default='')
    endorsement_photo = models.FileField(upload_to=producer_photo_path, storage=get_verification_storage, blank=True, null=True)

    registry_match = models.CharField(max_length=12, choices=RegistryMatch.choices, default=RegistryMatch.NONE)
    registry_entry = models.ForeignKey(RegistryEntry, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')

    status = models.CharField(max_length=12, choices=Status.choices, default=Status.SUBMITTED, db_index=True)
    route = models.CharField(max_length=6, choices=Route.choices, default=Route.MAO, db_index=True)
    escalation_reason = models.CharField(max_length=12, choices=EscalationReason.choices, blank=True, default='')
    escalated_at = models.DateTimeField(null=True, blank=True)
    field_visit_date = models.DateField(null=True, blank=True)
    field_visit_done = models.BooleanField(default=False)

    # Shown to the producer (plain words).
    decision_reason = models.TextField(blank=True, default='')
    # Never shown to the producer.
    internal_notes = models.TextField(blank=True, default='')
    decided_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    decided_by_role = models.CharField(max_length=6, blank=True, default='')
    decided_at = models.DateTimeField(null=True, blank=True)
    provisional_until = models.DateTimeField(null=True, blank=True, db_index=True)

    submitted_at = models.DateTimeField(auto_now_add=True)
    # Last time the MAO did anything with it; the SLA runs from here.
    last_mao_action_at = models.DateTimeField(null=True, blank=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-submitted_at', '-id']
        constraints = [
            models.UniqueConstraint(
                fields=['user'], condition=Q(status__in=['SUBMITTED', 'IN_REVIEW', 'FIELD_VISIT']),
                name='producers_one_open_verification_per_user',
            ),
        ]
        permissions = [
            ('review_any_producer', 'Can act on any producer verification (BagsakAni backup reviewer)'),
        ]

    def __str__(self):
        return f'Producer verification #{self.pk} {self.full_name} [{self.status}]'

    @property
    def is_open(self):
        return self.status in self.OPEN_STATUSES

    @property
    def reference_masked(self):
        return f'•••• {self.reference_last4}' if self.reference_last4 else ''


class ProducerVerificationEvent(models.Model):
    """Append-only history of every change."""

    class ActorRole(models.TextChoices):
        PRODUCER = 'PRODUCER', _('Producer')
        MAO = 'MAO', _('MAO')
        ADMIN = 'ADMIN', _('BagsakAni admin')
        SYSTEM = 'SYSTEM', _('System')

    verification = models.ForeignKey(ProducerVerification, on_delete=models.CASCADE, related_name='events')
    actor = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    actor_role = models.CharField(max_length=8, choices=ActorRole.choices)
    action = models.CharField(max_length=32)
    from_status = models.CharField(max_length=12, blank=True, default='')
    to_status = models.CharField(max_length=12, blank=True, default='')
    note = models.TextField(blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['created_at', 'id']
