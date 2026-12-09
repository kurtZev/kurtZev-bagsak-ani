from rest_framework import serializers

from .models import Commodity


class CommoditySerializer(serializers.ModelSerializer):
    units = serializers.SerializerMethodField()
    substitutes = serializers.SerializerMethodField()

    class Meta:
        model = Commodity
        fields = [
            'code', 'sector', 'group', 'name_en', 'name_fil', 'name_hil', 'default_unit', 'units',
            'unit_kg', 'shelf_life_hours', 'freshness_fact', 'sale_rule', 'needs_cold_chain',
            'substitutes', 'picture',
        ]

    def get_units(self, obj):
        return obj.units()

    def get_substitutes(self, obj):
        # Prefetched in the view; only active substitutes are offered.
        return [s.code for s in obj.substitutes.all() if s.is_active]


class CommoditySummarySerializer(serializers.ModelSerializer):
    """Small nested form used on product cards."""

    class Meta:
        model = Commodity
        fields = ['code', 'sector', 'group', 'name_en', 'name_fil', 'name_hil', 'picture',
                  'freshness_fact', 'sale_rule', 'needs_cold_chain']
