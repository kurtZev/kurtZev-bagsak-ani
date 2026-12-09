"""
Producer verification: is this seller really a farmer, fisherfolk or
livestock raiser?

Geography is the official PSA PSGC (Region > Province > City/Municipality >
Barangay), imported by `manage.py import_psgc` from a bundled fixture.
Highly urbanized / independent component cities have no admin province;
their geographic province (from the PSGC correspondence code) is kept for
display only.

Who checks (escalation chain, all through the /mao/ office portal):
- MAO: the Municipal / City Agriculture Office of the producer's town.
- PAO: the Provincial Agriculture Office. Sees every town in its province and
  takes cases when a town has no MAO, the MAO misses the SLA, or the MAO sends
  a case up. (Independent cities have no PAO, so they skip this level.)
- DA regional office (optional): sees and may act on every case in its region.
- BagsakAni super admin (/ops/producers/): last backup; can act on any case.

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


def _active_staff(qs):
    return qs.filter(is_active=True, user__is_active=True).exists()


class Region(models.Model):
    """PSGC region (Reg). code = 10-digit PSGC."""
    code = models.CharField(max_length=10, unique=True)
    name = models.CharField(max_length=120)
    psgc_release = models.CharField(max_length=12, blank=True, default='')

    class Meta:
        ordering = ['code']

    def __str__(self):
        return self.name


class Province(models.Model):
    """PSGC province (Prov). Independent cities are not provinces."""
    code = models.CharField(max_length=10, unique=True)
    name = models.CharField(max_length=120)
    region = models.ForeignKey(Region, on_delete=models.PROTECT, related_name='provinces')
    psgc_release = models.CharField(max_length=12, blank=True, default='')

    class Meta:
        ordering = ['name']

    def __str__(self):
        return self.name

    @property
    def has_active_pao(self):
        return _active_staff(self.office_staff.filter(level=OfficeStaff.Level.PAO))


class Municipality(models.Model):
    """PSGC city or municipality (City / Mun). The rollout switch is is_active."""

    class Kind(models.TextChoices):
        MUNICIPALITY = 'MUNICIPALITY', _('Municipality')
        COMPONENT_CITY = 'COMPONENT_CITY', _('Component city')
        ICC = 'ICC', _('Independent component city')
        HUC = 'HUC', _('Highly urbanized city')

    name = models.CharField(max_length=120)
    # Display text. For a city with no admin province (HUC / ICC outside a
    # province code, Metro Manila) this is the geographic province, if any.
    province = models.CharField(max_length=80)
    region = models.CharField(max_length=120, default='')
    kind = models.CharField(max_length=16, choices=Kind.choices, default=Kind.MUNICIPALITY)
    psgc_code = models.CharField(max_length=10, blank=True, default='')
    psgc_region = models.ForeignKey(Region, on_delete=models.PROTECT, null=True, blank=True, related_name='municipalities')
    # Admin province; NULL for independent cities (they have no provincial office).
    psgc_province = models.ForeignKey(
        Province, on_delete=models.PROTECT, null=True, blank=True, related_name='municipalities',
    )
    psgc_release = models.CharField(max_length=12, blank=True, default='')
    # Open for producers to apply and sell.
    is_active = models.BooleanField(default=False, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['province', 'name']
        verbose_name_plural = 'Municipalities'
        constraints = [
            models.UniqueConstraint(
                fields=['psgc_code'], condition=~Q(psgc_code=''), name='producers_municipality_unique_psgc',
            ),
        ]

    def __str__(self):
        return f'{self.name}, {self.province}' if self.province else self.name

    @property
    def has_active_mao(self):
        return _active_staff(self.office_staff.filter(level=OfficeStaff.Level.MAO))


class Barangay(models.Model):
    """PSGC barangay (Bgy). Manila's sub-municipality barangays belong to the City of Manila."""
    code = models.CharField(max_length=10, unique=True)
    name = models.CharField(max_length=120)
    municipality = models.ForeignKey(Municipality, on_delete=models.CASCADE, related_name='barangays')
    urban_rural = models.CharField(max_length=1, blank=True, default='')
    psgc_release = models.CharField(max_length=12, blank=True, default='')

    class Meta:
        ordering = ['name']
        indexes = [models.Index(fields=['municipality', 'name'])]

    def __str__(self):
        return self.name


class OfficeStaff(models.Model):
    """
    Staff of an agriculture office, scoped to exactly one area:
    MAO -> municipality, PAO -> province, DA_REGION -> region.
    """

    class Level(models.TextChoices):
        MAO = 'MAO', _('Municipal / City Agriculture Office')
        PAO = 'PAO', _('Provincial Agriculture Office')
        DA_REGION = 'DA_REGION', _('DA regional field office')

    class Role(models.TextChoices):
        HEAD = 'HEAD', _('Head of office')
        OFFICER = 'OFFICER', _('Agriculture officer / technician')

    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='office_memberships')
    level = models.CharField(max_length=10, choices=Level.choices, default=Level.MAO, db_index=True)
    municipality = models.ForeignKey(
        Municipality, on_delete=models.CASCADE, null=True, blank=True, related_name='office_staff',
    )
    province = models.ForeignKey(Province, on_delete=models.CASCADE, null=True, blank=True, related_name='office_staff')
    region = models.ForeignKey(Region, on_delete=models.CASCADE, null=True, blank=True, related_name='office_staff')
    role = models.CharField(max_length=8, choices=Role.choices, default=Role.OFFICER)
    is_active = models.BooleanField(default=True, db_index=True)
    invited_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+',
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = 'Agriculture office staff member'
        verbose_name_plural = 'Agriculture office staff'
        constraints = [
            # One active office per person: the portal is scoped by it.
            models.UniqueConstraint(
                fields=['user'], condition=Q(is_active=True), name='producers_one_active_office_membership',
            ),
            models.CheckConstraint(
                name='producers_office_staff_one_scope',
                condition=(
                    Q(level='MAO', municipality__isnull=False, province__isnull=True, region__isnull=True)
                    | Q(level='PAO', municipality__isnull=True, province__isnull=False, region__isnull=True)
                    | Q(level='DA_REGION', municipality__isnull=True, province__isnull=True, region__isnull=False)
                ),
            ),
        ]

    def __str__(self):
        return f'{self.user.email} @ {self.scope_name}'

    @property
    def scope_name(self):
        return str(self.municipality or self.province or self.region)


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
        PAO = 'PAO', _('Provincial Agriculture Office')
        ADMIN = 'ADMIN', _('BagsakAni admin (backup)')

    class EscalationReason(models.TextChoices):
        NO_MAO = 'NO_MAO', _('The town has no MAO on BagsakAni yet')
        NO_PAO = 'NO_PAO', _('The province has no PAO on BagsakAni yet')
        SLA = 'SLA', _('The office did not act in time')
        MAO_REQUEST = 'MAO_REQUEST', _('The MAO sent it up')
        PAO_REQUEST = 'PAO_REQUEST', _('The PAO sent it up')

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
    # The PSGC barangay when the producer picked one; the text stays for a
    # barangay missing from the list (new or renamed) and for display.
    barangay_ref = models.ForeignKey(Barangay, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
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
    # Last action by the office the case is routed to; the SLA runs from
    # here (or from escalated_at / submitted_at). Cleared on escalation.
    last_office_action_at = models.DateTimeField(null=True, blank=True)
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
        PAO = 'PAO', _('PAO')
        DA = 'DA', _('DA regional office')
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


class LocalPriceReport(models.Model):
    """
    A market price seen by an agriculture office in its own area: the most
    local price source the prices module reads. One row per town, commodity,
    market, day and unit (re-entering the same day updates it).
    """

    class Source(models.TextChoices):
        PORTAL = 'PORTAL', _('Typed in the office portal')
        CSV = 'CSV', _('CSV upload')

    municipality = models.ForeignKey(Municipality, on_delete=models.CASCADE, related_name='local_price_reports')
    commodity = models.ForeignKey('catalog.Commodity', on_delete=models.PROTECT, related_name='local_price_reports')
    market_name = models.CharField(max_length=120)
    observed_on = models.DateField(db_index=True)
    unit = models.CharField(max_length=10, default='kg')
    price_low = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    price_high = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    price_prevailing = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    note = models.CharField(max_length=255, blank=True, default='')
    source = models.CharField(max_length=6, choices=Source.choices, default=Source.PORTAL)
    reported_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, related_name='+')
    reporter_level = models.CharField(max_length=10, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-observed_on', 'commodity__name_en']
        constraints = [
            models.UniqueConstraint(
                fields=['municipality', 'commodity', 'market_name', 'observed_on', 'unit'],
                name='producers_local_price_one_per_day',
            ),
            models.CheckConstraint(
                name='producers_local_price_has_a_price',
                condition=Q(price_low__isnull=False) | Q(price_high__isnull=False) | Q(price_prevailing__isnull=False),
            ),
        ]

    def __str__(self):
        return f'{self.commodity} {self.market_name} {self.observed_on}'


class AssistedStore(models.Model):
    """
    A store listing an agriculture office starts for a farmer (assisted
    onboarding). Nothing goes live until the farmer opens it on their own
    account and confirms it with the code; then the shop and its products are
    made under the farmer's account, and the usual seller approval applies.
    """

    class Status(models.TextChoices):
        STARTED = 'STARTED', _('Waiting for the farmer to confirm')
        CONFIRMED = 'CONFIRMED', _('Confirmed by the farmer')
        CANCELLED = 'CANCELLED', _('Cancelled')

    code = models.CharField(max_length=12, unique=True)
    municipality = models.ForeignKey(Municipality, on_delete=models.PROTECT, related_name='assisted_stores')
    created_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, related_name='+')
    farmer_name = models.CharField(max_length=200)
    farmer_phone = models.CharField(max_length=20, blank=True, default='')
    shop_name = models.CharField(max_length=200)
    barangay = models.CharField(max_length=120, blank=True, default='')
    # [{name, unit, price, quantity, commodity_id}]
    products = models.JSONField(default=list, blank=True)
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.STARTED, db_index=True)
    confirmed_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                     related_name='+')
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.SET_NULL, null=True, blank=True,
                               related_name='assisted_stores')
    confirmed_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at']

    def __str__(self):
        return f'{self.shop_name} ({self.municipality}) [{self.status}]'
