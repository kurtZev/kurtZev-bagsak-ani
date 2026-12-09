from decimal import Decimal

from django.utils import timezone
from rest_framework import serializers

from catalog.models import Commodity

from .models import MatchOffer, Need


def commodity_summary(c):
    return {'code': c.code, 'name_en': c.name_en, 'name_fil': c.name_fil, 'name_hil': c.name_hil,
            'picture': c.picture, 'sector': c.sector, 'default_unit': c.default_unit}


class OfferForBuyerSerializer(serializers.ModelSerializer):
    seller_name = serializers.CharField(source='seller.shop_name', read_only=True)
    product_id = serializers.IntegerField(source='product.id', read_only=True)
    product_name = serializers.CharField(source='product.name', read_only=True)
    product_unit = serializers.CharField(source='product.unit', read_only=True)
    commodity = serializers.SerializerMethodField()

    class Meta:
        model = MatchOffer
        fields = ['id', 'status', 'seller_name', 'product_id', 'product_name', 'product_unit', 'commodity',
                  'quantity', 'need_qty', 'unit_price', 'score', 'reasons', 'is_substitute', 'distance_km', 'scope',
                  'respond_by', 'order']

    def get_commodity(self, obj):
        return commodity_summary(obj.product.commodity)


class OfferForSellerSerializer(serializers.ModelSerializer):
    """What the farmer sees: the buyer's need, never the buyer's name or exact address."""
    product_id = serializers.IntegerField(source='product.id', read_only=True)
    product_name = serializers.CharField(source='product.name', read_only=True)
    product_unit = serializers.CharField(source='product.unit', read_only=True)
    commodity = serializers.SerializerMethodField()
    needed_by = serializers.DateField(source='need.needed_by', read_only=True)
    window_start = serializers.TimeField(source='need.window_start', read_only=True)
    window_end = serializers.TimeField(source='need.window_end', read_only=True)
    delivery = serializers.CharField(source='need.delivery', read_only=True)
    buyer_type = serializers.SerializerMethodField()
    you_receive = serializers.SerializerMethodField()

    class Meta:
        model = MatchOffer
        fields = ['id', 'status', 'product_id', 'product_name', 'product_unit', 'commodity', 'quantity',
                  'unit_price', 'reasons', 'distance_km', 'needed_by', 'window_start', 'window_end',
                  'delivery', 'buyer_type', 'respond_by', 'you_receive', 'order']

    def get_commodity(self, obj):
        return commodity_summary(obj.product.commodity)

    def get_buyer_type(self, obj):
        profile = getattr(obj.need.buyer, 'buyer_profile', None)
        return profile.buyer_type if profile else 'HOUSEHOLD'

    def get_you_receive(self, obj):
        from market.commission import split
        from market.suki import rate_for

        suki_rate, suki = rate_for(obj.need.buyer, obj.product.seller)
        rate, commission, net = split(obj.unit_price * obj.quantity, suki_rate)
        return {'sale': str((obj.unit_price * obj.quantity).quantize(Decimal('0.01'))),
                'rate': str(rate), 'commission': str(commission), 'you_receive': str(net), 'suki': suki}


class NeedSerializer(serializers.ModelSerializer):
    commodity = serializers.SlugRelatedField(slug_field='code', queryset=Commodity.objects.filter(is_active=True))
    commodity_info = serializers.SerializerMethodField()
    offers = serializers.SerializerMethodField()
    status_display = serializers.CharField(source='get_status_display', read_only=True)
    found_qty = serializers.SerializerMethodField()
    remaining_qty = serializers.SerializerMethodField()

    class Meta:
        model = Need
        fields = ['id', 'commodity', 'commodity_info', 'quantity', 'unit', 'frequency', 'weekday', 'needed_by',
                  'window_start', 'window_end', 'max_price', 'allow_substitutes', 'delivery', 'latitude',
                  'longitude', 'address', 'psgc_code', 'notes', 'status', 'status_display', 'choice', 'filled_qty',
                  'found_qty', 'remaining_qty', 'series_root', 'offers', 'created_at', 'closed_at']
        read_only_fields = ['status', 'choice', 'filled_qty', 'series_root', 'created_at', 'closed_at']

    def get_commodity_info(self, obj):
        return commodity_summary(obj.commodity)

    def get_offers(self, obj):
        shown = obj.offers.filter(status__in=[MatchOffer.Status.OFFERED, MatchOffer.Status.ACCEPTED,
                                              MatchOffer.Status.ORDERED]).select_related('product__commodity', 'seller')
        return OfferForBuyerSerializer(shown, many=True).data

    def get_found_qty(self, obj):
        accepted = sum((o.need_qty for o in obj.offers.filter(status=MatchOffer.Status.ACCEPTED)), Decimal('0'))
        return str(obj.filled_qty + accepted)

    def get_remaining_qty(self, obj):
        return str(obj.remaining_qty())

    def validate_quantity(self, value):
        if value <= 0:
            raise serializers.ValidationError('Enter how much you need.')
        return value

    def validate(self, attrs):
        commodity = attrs.get('commodity') or getattr(self.instance, 'commodity', None)
        unit = (attrs.get('unit') or getattr(self.instance, 'unit', None) or commodity.default_unit).strip().lower()
        if unit not in commodity.units() and commodity.to_kg(Decimal('1'), unit) is None:
            raise serializers.ValidationError({'unit': f'{commodity.name_en} is sold by {", ".join(commodity.units())}.'})
        attrs['unit'] = unit
        needed_by = attrs.get('needed_by') or getattr(self.instance, 'needed_by', None)
        if needed_by and needed_by < timezone.localdate():
            raise serializers.ValidationError({'needed_by': 'Choose today or a later day.'})
        freq = attrs.get('frequency', getattr(self.instance, 'frequency', Need.Frequency.ONCE))
        weekday = attrs.get('weekday', getattr(self.instance, 'weekday', None))
        if freq == Need.Frequency.WEEKLY and weekday is None and needed_by:
            attrs['weekday'] = needed_by.weekday()
        if weekday is not None and not 0 <= weekday <= 6:
            raise serializers.ValidationError({'weekday': 'Day of week is 0 (Monday) to 6 (Sunday).'})
        ws, we = attrs.get('window_start'), attrs.get('window_end')
        if ws and we and we <= ws:
            raise serializers.ValidationError({'window_end': 'The end time must be after the start time.'})
        if attrs.get('psgc_code'):
            from market import geo

            code = geo.clean(attrs['psgc_code'])
            if not code:
                raise serializers.ValidationError({'psgc_code': 'Use the 10-digit PSGC code of the barangay or town.'})
            attrs['psgc_code'] = code
        if (attrs.get('latitude') is None) != (attrs.get('longitude') is None):
            raise serializers.ValidationError({'latitude': 'Give both latitude and longitude, or neither.'})
        return attrs


class DecideSerializer(serializers.Serializer):
    choice = serializers.ChoiceField(choices=Need.Choice.choices)
    payment_method = serializers.CharField(required=False)
    for_someone_else = serializers.BooleanField(required=False)
    transaction_method = serializers.CharField(required=False)
    recipient_name = serializers.CharField(required=False, allow_blank=True)
    recipient_phone = serializers.CharField(required=False, allow_blank=True)
    delivery_address = serializers.CharField(required=False, allow_blank=True)
    delivery_notes = serializers.CharField(required=False, allow_blank=True)
    meetup_details = serializers.CharField(required=False, allow_blank=True)
    delivery_latitude = serializers.DecimalField(max_digits=10, decimal_places=6, required=False)
    delivery_longitude = serializers.DecimalField(max_digits=10, decimal_places=6, required=False)
    # After a PRICE_CHANGED answer: {offer_id: the new unit price the buyer agreed to}.
    seen_prices = serializers.DictField(child=serializers.DecimalField(max_digits=10, decimal_places=2), required=False)
