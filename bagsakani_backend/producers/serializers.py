from django.utils import timezone
from rest_framework import serializers

from config.upload_validation import validate_image_upload, validate_verification_upload

from .models import Barangay, Municipality, ProducerVerification as PV, Province, Region, Sector


class RegionSerializer(serializers.ModelSerializer):
    class Meta:
        model = Region
        fields = ['id', 'code', 'name']


class ProvinceSerializer(serializers.ModelSerializer):
    class Meta:
        model = Province
        fields = ['id', 'code', 'name', 'region_id']


class MunicipalitySerializer(serializers.ModelSerializer):
    # province / region: display names (for an independent city, its geographic province).
    class Meta:
        model = Municipality
        fields = ['id', 'name', 'province', 'region', 'kind', 'psgc_code', 'province_id', 'region_id']

    province_id = serializers.IntegerField(source='psgc_province_id', read_only=True)
    region_id = serializers.IntegerField(source='psgc_region_id', read_only=True)


class BarangaySerializer(serializers.ModelSerializer):
    class Meta:
        model = Barangay
        fields = ['id', 'code', 'name']


class _SectorsField(serializers.Field):
    """Accepts ["CROPS","FISHERIES"], "CROPS,FISHERIES", or repeated form fields."""

    def to_internal_value(self, data):
        if isinstance(data, str):
            data = [p for p in data.replace(';', ',').split(',')]
        if not isinstance(data, (list, tuple)):
            raise serializers.ValidationError('Choose at least one: crops, fish, livestock.')
        values = []
        for item in data:
            value = str(item).strip().upper()
            if not value:
                continue
            if value not in Sector.values:
                raise serializers.ValidationError(f'Unknown sector "{item}".')
            if value not in values:
                values.append(value)
        if not values:
            raise serializers.ValidationError('Choose at least one: crops, fish, livestock.')
        return values

    def to_representation(self, value):
        return value


class ProducerVerificationCreateSerializer(serializers.Serializer):
    sectors = _SectorsField()
    id_type = serializers.ChoiceField(choices=PV.IdType.choices)
    reference_number = serializers.CharField(max_length=64, required=False, allow_blank=True, default='')
    full_name = serializers.CharField(max_length=255)
    birth_date = serializers.DateField(required=False, allow_null=True)
    municipality_id = serializers.PrimaryKeyRelatedField(
        source='municipality', queryset=Municipality.objects.filter(is_active=True),
        error_messages={'does_not_exist': 'BagsakAni is not open in this town yet.'},
    )
    # Pick from the PSGC list (barangay_id); type it only if it is missing there.
    barangay_id = serializers.PrimaryKeyRelatedField(
        source='barangay_ref', queryset=Barangay.objects.all(), required=False, allow_null=True,
    )
    barangay = serializers.CharField(max_length=120, required=False, allow_blank=True, default='')
    id_photo = serializers.FileField(required=False, allow_null=True)
    place_photo = serializers.FileField()
    place_latitude = serializers.DecimalField(max_digits=9, decimal_places=6, required=False, allow_null=True)
    place_longitude = serializers.DecimalField(max_digits=9, decimal_places=6, required=False, allow_null=True)
    place_photo_taken_at = serializers.DateTimeField(required=False, allow_null=True)
    endorsement_type = serializers.ChoiceField(choices=PV.Endorsement.choices, required=False, allow_blank=True, default='')
    endorsement_photo = serializers.FileField(required=False, allow_null=True)

    def validate_id_photo(self, value):
        # Original kept (private bucket); the reviewer needs to read the card.
        return validate_image_upload(value, max_mb=8, field_label='ID photo', strip_metadata=False)

    def validate_place_photo(self, value):
        return validate_image_upload(value, max_mb=8, field_label='Farm / boat / animals photo', strip_metadata=False)

    def validate_endorsement_photo(self, value):
        return validate_verification_upload(value, max_mb=10)

    def validate_place_photo_taken_at(self, value):
        if value and value > timezone.now() + timezone.timedelta(minutes=10):
            raise serializers.ValidationError('The photo time is in the future.')
        return value

    def validate(self, attrs):
        id_type = attrs['id_type']
        number = (attrs.get('reference_number') or '').strip()
        if id_type in (PV.IdType.RSBSA, PV.IdType.FISHR) and not number:
            raise serializers.ValidationError({'reference_number': 'Type your RSBSA or FishR number.'})
        if id_type != PV.IdType.BARANGAY_CERT and not attrs.get('id_photo'):
            raise serializers.ValidationError({'id_photo': 'Take a photo of your ID or card.'})
        if id_type == PV.IdType.BARANGAY_CERT and not (attrs.get('id_photo') or attrs.get('endorsement_photo')):
            raise serializers.ValidationError({'endorsement_photo': 'Take a photo of your barangay certification.'})
        if attrs.get('endorsement_type') and not attrs.get('endorsement_photo'):
            raise serializers.ValidationError({'endorsement_photo': 'Take a photo of the certification or endorsement.'})
        ref = attrs.get('barangay_ref')
        if ref is not None:
            if ref.municipality_id != attrs['municipality'].pk:
                raise serializers.ValidationError({'barangay_id': 'This barangay is not in the chosen town.'})
            attrs['barangay'] = ref.name
        elif not attrs.get('barangay', '').strip():
            raise serializers.ValidationError({'barangay_id': 'Choose your barangay.'})
        if (attrs.get('place_latitude') is None) != (attrs.get('place_longitude') is None):
            raise serializers.ValidationError({'place_latitude': 'Send both latitude and longitude.'})
        return attrs


# Plain-language "what now" for the app, per status. Kept short for read-aloud.
NEXT_STEP = {
    None: ('Get verified', 'Send your RSBSA or FishR number and a photo of your farm, boat or animals.'),
    PV.Status.SUBMITTED: ('Papers sent', 'The agriculture office will check your papers. We will tell you here.'),
    PV.Status.IN_REVIEW: ('Being checked', 'The agriculture office is checking your papers.'),
    PV.Status.FIELD_VISIT: ('Farm visit', 'The agriculture office will visit you. Please be there on the day.'),
    PV.Status.NEEDS_MORE: ('Send more information', 'Read the note below, then send your papers again.'),
    PV.Status.VERIFIED: ('Verified', 'You can sell on BagsakAni.'),
    PV.Status.PROVISIONAL: ('You can sell for now',
                            'Register for RSBSA or FishR at your Municipal Agriculture Office (free), '
                            'then send your number before the date shown.'),
    PV.Status.REJECTED: ('Not approved', 'Read the reason below. You can visit your Municipal Agriculture Office.'),
    PV.Status.EXPIRED: ('Show your RSBSA or FishR number',
                        'Your provisional time ended. Send your RSBSA or FishR number to sell again.'),
}


class ProducerVerificationSerializer(serializers.ModelSerializer):
    """What the producer sees about their own case. No registry data, no notes."""

    municipality = MunicipalitySerializer(read_only=True)
    reference_number_masked = serializers.CharField(source='reference_masked', read_only=True)
    status_label = serializers.CharField(source='get_status_display', read_only=True)
    barangay_id = serializers.IntegerField(source='barangay_ref_id', read_only=True)
    id_type_label = serializers.CharField(source='get_id_type_display', read_only=True)

    class Meta:
        model = PV
        fields = [
            'id', 'status', 'status_label', 'sectors', 'id_type', 'id_type_label', 'reference_number_masked',
            'full_name', 'municipality', 'barangay', 'barangay_id', 'endorsement_type', 'field_visit_date',
            'decision_reason', 'provisional_until', 'submitted_at', 'decided_at',
        ]


def status_payload(user):
    from .services import current_clearance
    latest = PV.objects.filter(user=user).select_related('municipality').order_by('-submitted_at', '-id').first()
    level, cleared = current_clearance(user)
    status = latest.status if latest else None
    title, next_step = NEXT_STEP[status]
    # An upgrade attempt in progress while already selling: say both.
    if level and latest and latest.is_open:
        next_step = f'You can keep selling while we check your new papers. {next_step}'
    return {
        'status': status,
        'title': title,
        'next_step': next_step,
        # The real gate is the seller profile (also true for sellers approved
        # before producer checks existed).
        'can_sell': bool(getattr(getattr(user, 'seller_profile', None), 'is_approved', False)),
        'clearance': level,
        'provisional_until': cleared.provisional_until if level == PV.Status.PROVISIONAL else None,
        'can_submit': not (latest and latest.is_open),
        'verification': ProducerVerificationSerializer(latest).data if latest else None,
    }
