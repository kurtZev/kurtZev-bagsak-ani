from rest_framework import serializers

from .models import BuyerProfile, SellerBalanceEntry, StarterItem


class BuyerProfileSerializer(serializers.ModelSerializer):
    buyer_type_display = serializers.CharField(source='get_buyer_type_display', read_only=True)
    reservation_needs_payment = serializers.SerializerMethodField()

    class Meta:
        model = BuyerProfile
        fields = ['buyer_type', 'buyer_type_display', 'business_name', 'latitude', 'longitude', 'barangay',
                  'municipality', 'psgc_code', 'address', 'delivery_preference', 'preferred_categories',
                  'buying_style', 'onboarding_completed', 'no_show_count', 'reservation_needs_payment']
        read_only_fields = ['no_show_count']

    def get_reservation_needs_payment(self, obj):
        from .models import MarketSettings

        return obj.no_show_count >= MarketSettings.get().no_show_limit

    def validate_psgc_code(self, value):
        from .geo import clean

        if value and not clean(value):
            raise serializers.ValidationError('Use the 10-digit PSGC code of the barangay or town.')
        return clean(value)

    def validate(self, attrs):
        lat = attrs.get('latitude', getattr(self.instance, 'latitude', None))
        lng = attrs.get('longitude', getattr(self.instance, 'longitude', None))
        if (lat is None) != (lng is None):
            raise serializers.ValidationError({'latitude': 'Give both latitude and longitude, or neither.'})
        return attrs


class StarterItemSerializer(serializers.ModelSerializer):
    commodity = serializers.SerializerMethodField()

    class Meta:
        model = StarterItem
        fields = ['id', 'buyer_type', 'commodity', 'quantity', 'unit', 'frequency']

    def get_commodity(self, obj):
        from matching.serializers import commodity_summary

        return commodity_summary(obj.commodity)


class StarterUseItemSerializer(serializers.Serializer):
    starter_item_id = serializers.IntegerField()
    quantity = serializers.DecimalField(max_digits=10, decimal_places=2, required=False)


class StarterUseSerializer(serializers.Serializer):
    needed_by = serializers.DateField()
    delivery = serializers.ChoiceField(choices=['DELIVERY', 'PICKUP'], required=False)
    items = StarterUseItemSerializer(many=True)


class BalanceEntrySerializer(serializers.ModelSerializer):
    kind_display = serializers.CharField(source='get_kind_display', read_only=True)
    order_number = serializers.CharField(source='order.order_number', read_only=True, default=None)

    class Meta:
        model = SellerBalanceEntry
        fields = ['id', 'kind', 'kind_display', 'amount', 'order_number', 'note', 'created_at']
