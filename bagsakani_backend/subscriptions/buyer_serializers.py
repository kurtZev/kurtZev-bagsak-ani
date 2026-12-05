from rest_framework import serializers

from config.upload_validation import validate_image_upload

from .models import BuyerSubscriptionRequest


class BuyerSubscribeSerializer(serializers.Serializer):
    """Input of a buyer subscription request. Status is never accepted from the client."""
    plan_id = serializers.IntegerField(min_value=1)
    receipt = serializers.FileField()
    payment_reference = serializers.CharField(
        required=False, allow_blank=True, default='', max_length=100, trim_whitespace=True,
    )

    def validate_receipt(self, value):
        return validate_image_upload(value, max_mb=5, field_label='Payment receipt')


class BuyerSubscriptionRequestSerializer(serializers.ModelSerializer):
    has_receipt = serializers.SerializerMethodField()

    class Meta:
        model = BuyerSubscriptionRequest
        fields = [
            'id',
            'plan_id',
            'plan_name',
            'price',
            'duration_days',
            'status',
            'payment_method',
            'payment_reference',
            'has_receipt',
            'submitted_at',
            'reviewed_at',
            'rejection_reason',
            'activated_at',
            'expires_at',
        ]
        read_only_fields = fields

    def get_has_receipt(self, obj):
        return bool(obj.receipt)


class AdminBuyerSubscriptionRequestSerializer(BuyerSubscriptionRequestSerializer):
    user_id = serializers.IntegerField(source='user.id', read_only=True)
    user_email = serializers.EmailField(source='user.email', read_only=True)
    user_name = serializers.CharField(source='user.name', read_only=True)
    reviewed_by_email = serializers.EmailField(source='reviewed_by.email', read_only=True, default=None)
    receipt_url = serializers.SerializerMethodField()

    class Meta(BuyerSubscriptionRequestSerializer.Meta):
        fields = BuyerSubscriptionRequestSerializer.Meta.fields + [
            'user_id',
            'user_email',
            'user_name',
            'reviewed_by_email',
            'receipt_url',
            'paid_to_account_name',
            'paid_to_account_number',
            'admin_note',
        ]
        read_only_fields = fields

    def get_receipt_url(self, obj):
        # A short-lived signed URL on Supabase; the bucket is private.
        if not obj.receipt:
            return None
        try:
            url = obj.receipt.url
        except Exception:
            return None
        request = self.context.get('request')
        if request is not None and url.startswith('/'):
            return request.build_absolute_uri(url)
        return url
