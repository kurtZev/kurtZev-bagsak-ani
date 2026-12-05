from datetime import timedelta
from decimal import Decimal

from django.urls import reverse
from django.utils import timezone
from rest_framework import serializers

from config.upload_validation import validate_image_upload

from .models import SellerSubscription, SubscriptionRequest


class SellerSubscriptionSerializer(serializers.ModelSerializer):
    max_products = serializers.IntegerField(read_only=True)
    max_images_per_product = serializers.IntegerField(read_only=True)
    promo_limit = serializers.IntegerField(read_only=True)
    featured_limit = serializers.IntegerField(read_only=True)
    seller_badge = serializers.CharField(read_only=True)
    effective_plan_id = serializers.CharField(read_only=True)
    current_plan_id = serializers.CharField(read_only=True)
    ai_scan_limit = serializers.IntegerField(read_only=True)
    max_locations = serializers.IntegerField(read_only=True)
    is_active = serializers.BooleanField(source='is_paid_plan_active', read_only=True)
    is_trial_active = serializers.BooleanField(read_only=True)
    can_promote = serializers.SerializerMethodField()
    can_feature = serializers.SerializerMethodField()

    class Meta:
        model = SellerSubscription
        fields = [
            'id',
            'plan_id',
            'plan_name',
            'effective_plan_id',
            'current_plan_id',
            'is_active',
            'is_trial_active',
            'trial_started_at',
            'trial_ends_at',
            'price',
            'status',
            'start_date',
            'end_date',
            'promotions_used',
            'featured_products_used',
            'max_products',
            'max_images_per_product',
            'ai_scan_limit',
            'max_locations',
            'promo_limit',
            'featured_limit',
            'seller_badge',
            'can_promote',
            'can_feature',
            'usage_period_start',
            'created_at',
            'updated_at',
        ]
        # Nothing on the entitlement is client-writable.
        read_only_fields = fields

    def to_representation(self, obj):
        from products.models import ProductPromotion
        from .entitlements import credit_usage

        data = super().to_representation(obj)
        # The credit counters come from the placement ledger, not stored ints.
        promoted = credit_usage(obj.user, ProductPromotion.Kind.PROMOTED)
        featured = credit_usage(obj.user, ProductPromotion.Kind.FEATURED)
        data['promotions_used'] = promoted['used']
        data['featured_products_used'] = featured['used']
        data['can_promote'] = promoted['remaining'] > 0
        data['can_feature'] = featured['remaining'] > 0
        return data

    def get_can_promote(self, obj):
        return False

    def get_can_feature(self, obj):
        return False


class SubscribeRequestSerializer(serializers.Serializer):
    """
    Input of a plan change. For Pro / Premium this is the GCash payment:
    reference number, amount, date and the GCash receipt are all required.
    Price, status, the receipt override and every review field are never
    accepted from the client.
    """
    plan_id = serializers.ChoiceField(choices=['free', 'pro', 'premium'])
    payment_method = serializers.ChoiceField(
        choices=['GCASH'], required=False, default='GCASH',
        error_messages={'invalid_choice': 'Subscriptions can only be paid through GCash.'},
    )
    payment_reference = serializers.CharField(
        required=False, allow_blank=True, default='', max_length=100, trim_whitespace=True,
    )
    amount_paid = serializers.DecimalField(
        max_digits=10, decimal_places=2, min_value=Decimal('0.01'), required=False, allow_null=True,
    )
    payment_date = serializers.DateField(required=False, allow_null=True)
    receipt = serializers.FileField(required=False, allow_null=True)

    def validate_receipt(self, value):
        return validate_image_upload(value, max_mb=5, field_label='Payment receipt')

    def validate_payment_date(self, value):
        # The app sends the phone's local date; allow a day for clock skew.
        if value and value > timezone.localdate() + timedelta(days=1):
            raise serializers.ValidationError('The payment date cannot be in the future.')
        return value

    def validate(self, attrs):
        if attrs['plan_id'] == 'free':
            return attrs
        errors = {}
        if not attrs.get('receipt'):
            errors['receipt'] = 'Please upload your GCash payment receipt before submitting.'
        if not (attrs.get('payment_reference') or '').strip():
            errors['payment_reference'] = 'Please enter the GCash reference number.'
        if attrs.get('amount_paid') is None:
            errors['amount_paid'] = 'Please enter the amount you paid.'
        if not attrs.get('payment_date'):
            errors['payment_date'] = 'Please enter the date you paid.'
        if errors:
            raise serializers.ValidationError(errors)
        return attrs


class SubscriptionRequestSerializer(serializers.ModelSerializer):
    plan_name = serializers.CharField(read_only=True)
    has_receipt = serializers.SerializerMethodField()
    amount_matches = serializers.BooleanField(read_only=True)
    receipt_url = serializers.SerializerMethodField()

    class Meta:
        model = SubscriptionRequest
        fields = [
            'id',
            'plan_id',
            'plan_name',
            'price',
            'duration_days',
            'status',
            'payment_status',
            'payment_method',
            'payment_reference',
            'amount_paid',
            'amount_matches',
            'payment_date',
            'has_receipt',
            'receipt_url',
            'paid_to_account_name',
            'paid_to_account_number',
            'submitted_at',
            'reviewed_at',
            'rejection_reason',
            'activated_at',
            'expires_at',
        ]
        read_only_fields = fields

    def get_has_receipt(self, obj):
        return bool(obj.receipt)

    def get_receipt_url(self, obj):
        # The owner's own, authenticated route; never the storage path.
        if not obj.receipt:
            return None
        url = reverse('subscription_request_receipt', args=[obj.pk])
        request = self.context.get('request')
        return request.build_absolute_uri(url) if request is not None else url


class AdminSubscriptionRequestSerializer(SubscriptionRequestSerializer):
    user_id = serializers.IntegerField(source='user.id', read_only=True)
    user_email = serializers.EmailField(source='user.email', read_only=True)
    user_name = serializers.CharField(source='user.name', read_only=True)
    reviewed_by_email = serializers.EmailField(source='reviewed_by.email', read_only=True, default=None)
    current_plan_id = serializers.SerializerMethodField()
    current_plan_expires_at = serializers.SerializerMethodField()

    class Meta(SubscriptionRequestSerializer.Meta):
        fields = SubscriptionRequestSerializer.Meta.fields + [
            'user_id',
            'user_email',
            'user_name',
            'reviewed_by_email',
            'admin_note',
            'receipt_override',
            'receipt_override_reason',
            'current_plan_id',
            'current_plan_expires_at',
        ]
        read_only_fields = fields

    def _entitlement(self, obj):
        try:
            return obj.user.subscription
        except SellerSubscription.DoesNotExist:
            return None

    def get_current_plan_id(self, obj):
        sub = self._entitlement(obj)
        return sub.effective_plan_id if sub else SellerSubscription.PlanId.FREE.value

    def get_current_plan_expires_at(self, obj):
        sub = self._entitlement(obj)
        return sub.end_date if sub and sub.is_paid_plan_active else None


class ReceiptOverrideSerializer(serializers.Serializer):
    reason = serializers.CharField(required=False, allow_blank=True, default='', max_length=1000)


class SubscriptionRejectionSerializer(serializers.Serializer):
    reason = serializers.CharField(required=False, allow_blank=True, default='', max_length=500)
