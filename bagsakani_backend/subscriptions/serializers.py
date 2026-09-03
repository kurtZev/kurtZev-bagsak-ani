from rest_framework import serializers
from .models import SellerSubscription


class SellerSubscriptionSerializer(serializers.ModelSerializer):
    max_products = serializers.IntegerField(read_only=True)
    promo_limit = serializers.IntegerField(read_only=True)
    featured_limit = serializers.IntegerField(read_only=True)
    seller_badge = serializers.CharField(read_only=True)
    can_promote = serializers.BooleanField(source='can_promote', read_only=True)
    can_feature = serializers.BooleanField(source='can_feature', read_only=True)

    class Meta:
        model = SellerSubscription
        fields = [
            'id',
            'plan_id',
            'plan_name',
            'price',
            'status',
            'start_date',
            'end_date',
            'promotions_used',
            'featured_products_used',
            'max_products',
            'promo_limit',
            'featured_limit',
            'seller_badge',
            'can_promote',
            'can_feature',
            'usage_period_start',
            'created_at',
            'updated_at',
        ]
        read_only_fields = ['id', 'created_at', 'updated_at']


class SubscribeRequestSerializer(serializers.Serializer):
    plan_id = serializers.ChoiceField(choices=['free', 'pro', 'premium'])
    payment_method = serializers.CharField(required=False, default='GCASH')
