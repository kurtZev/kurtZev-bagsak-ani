from rest_framework import serializers
from .models import SellerSubscription


class SellerSubscriptionSerializer(serializers.ModelSerializer):
    max_products = serializers.IntegerField(read_only=True)
    max_images_per_product = serializers.IntegerField(read_only=True)
    promo_limit = serializers.IntegerField(read_only=True)
    featured_limit = serializers.IntegerField(read_only=True)
    seller_badge = serializers.CharField(read_only=True)
    # `can_promote` / `can_feature` are methods on the model, not properties,
    # so they are called explicitly here. Declaring them as BooleanFields with
    # a redundant `source` made DRF assert and every subscription response
    # fail with a 500.
    can_promote = serializers.SerializerMethodField()
    can_feature = serializers.SerializerMethodField()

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
            'max_images_per_product',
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

    def get_can_promote(self, obj):
        return obj.can_promote()

    def get_can_feature(self, obj):
        return obj.can_feature()


class SubscribeRequestSerializer(serializers.Serializer):
    plan_id = serializers.ChoiceField(choices=['free', 'pro', 'premium'])
    payment_method = serializers.CharField(required=False, default='GCASH')
