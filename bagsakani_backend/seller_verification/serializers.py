from datetime import timedelta

from django.conf import settings
from rest_framework import serializers

from config.upload_validation import validate_image_upload

from .documents import DOCUMENT_TYPE_CHOICES
from .models import SellerVerification
from .services.otp import CODE_LENGTH

# Smallest acceptable side, in pixels. A UX gate like the app's own checks:
# authenticity is decided by ID Analyzer, never by these.
MIN_DOCUMENT_SIDE = 600
MIN_SELFIE_SIDE = 320
MAX_SELFIE_FRAMES = 3


def _check_size(uploaded, min_side, label):
    from PIL import Image as PILImage

    uploaded.seek(0)
    try:
        with PILImage.open(uploaded) as image:
            width, height = image.size
    finally:
        uploaded.seek(0)
    if min(width, height) < min_side:
        raise serializers.ValidationError(
            f'{label} is too small. Please take the photo again closer, in good light.'
        )
    return uploaded


def _document_image(value, label):
    validate_image_upload(value, max_mb=settings.SELLER_VERIFICATION_MAX_DOCUMENT_MB, field_label=label)
    return _check_size(value, MIN_DOCUMENT_SIDE, label)


class StartSerializer(serializers.Serializer):
    restart = serializers.BooleanField(required=False, default=False)


class DocumentSubmitSerializer(serializers.Serializer):
    document_type = serializers.ChoiceField(
        choices=DOCUMENT_TYPE_CHOICES,
        error_messages={'invalid_choice': 'Please choose one of the supported IDs.'},
    )
    document_front = serializers.FileField()
    document_back = serializers.FileField(required=False, allow_null=True)

    def validate_document_front(self, value):
        return _document_image(value, 'The photo of the front of your ID')

    def validate_document_back(self, value):
        if value is None:
            return value
        return _document_image(value, 'The photo of the back of your ID')


class SelfieSubmitSerializer(serializers.Serializer):
    selfie = serializers.ListField(
        child=serializers.FileField(), min_length=1, max_length=MAX_SELFIE_FRAMES,
        error_messages={'min_length': 'Please take a selfie.'},
    )

    def validate_selfie(self, frames):
        for frame in frames:
            validate_image_upload(frame, max_mb=settings.SELLER_VERIFICATION_MAX_SELFIE_MB, field_label='Selfie')
            _check_size(frame, MIN_SELFIE_SIDE, 'The selfie')
        return frames


class MobileSendSerializer(serializers.Serializer):
    mobile_number = serializers.CharField(max_length=32, trim_whitespace=True)


class MobileVerifySerializer(serializers.Serializer):
    code = serializers.RegexField(
        rf'^\d{{{CODE_LENGTH}}}$',
        error_messages={'invalid': f'Enter the {CODE_LENGTH}-digit code from the text message.'},
    )


class SellerVerificationStatusSerializer(serializers.ModelSerializer):
    """The seller's own view of a verification: results, never extracted data."""
    document_type_label = serializers.CharField(read_only=True)
    document = serializers.SerializerMethodField()
    selfie = serializers.SerializerMethodField()
    mobile = serializers.SerializerMethodField()
    rejection_reason = serializers.SerializerMethodField()

    class Meta:
        model = SellerVerification
        fields = [
            'id', 'status', 'current_step', 'document_type', 'document_type_label',
            'document_verified', 'face_match_verified', 'liveness_verified', 'mobile_verified',
            'document', 'selfie', 'mobile', 'rejection_reason',
            'submitted_at', 'reviewed_at', 'created_at', 'updated_at',
        ]
        read_only_fields = fields

    def get_document(self, obj):
        return {
            'outcome': obj.document_outcome or None,
            'verified': obj.document_verified,
            'review_required': obj.document_review_required,
            'attempts': obj.document_attempts,
        }

    def get_selfie(self, obj):
        return {
            'outcome': obj.selfie_outcome or None,
            'face_match_verified': obj.face_match_verified,
            'liveness_verified': obj.liveness_verified,
            'review_required': obj.selfie_review_required,
            'attempts': obj.selfie_attempts,
        }

    def get_mobile(self, obj):
        resend_at = None
        if obj.otp_sent_at:
            resend_at = obj.otp_sent_at + timedelta(seconds=settings.SELLER_OTP_RESEND_COOLDOWN)
        return {
            'verified': obj.mobile_verified,
            'number_masked': obj.mobile_number_masked,
            'code_sent': bool(obj.otp_hash),
            'code_expires_at': obj.otp_expires_at if obj.otp_hash else None,
            'resend_available_at': resend_at,
        }

    def get_rejection_reason(self, obj):
        if obj.status in (SellerVerification.Status.REJECTED, SellerVerification.Status.RESUBMISSION_REQUIRED):
            return obj.rejection_reason or None
        return None
