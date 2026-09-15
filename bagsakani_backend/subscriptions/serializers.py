from rest_framework import serializers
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
    plan_id = serializers.ChoiceField(choices=['free', 'pro', 'premium'])
    payment_method = serializers.CharField(required=False, default='GCASH', max_length=30)
    payment_reference = serializers.CharField(
        required=False, allow_blank=True, default='', max_length=100,
    )


class SubscriptionRequestSerializer(serializers.ModelSerializer):
    plan_name = serializers.CharField(read_only=True)

    class Meta:
        model = SubscriptionRequest
        fields = [
            'id',
            'plan_id',
            'plan_name',
            'price',
            'duration_days',
            'status',
            'payment_method',
            'payment_reference',
            'submitted_at',
            'reviewed_at',
            'rejection_reason',
            'activated_at',
            'expires_at',
        ]
        read_only_fields = fields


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


class SubscriptionRejectionSerializer(serializers.Serializer):
    reason = serializers.CharField(required=False, allow_blank=True, default='', max_length=500)
