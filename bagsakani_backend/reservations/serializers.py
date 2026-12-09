from rest_framework import serializers

from .models import Hold, PreOrder


class _ProductBits(serializers.ModelSerializer):
    product_name = serializers.CharField(source='product.name', read_only=True)
    product_unit = serializers.CharField(source='product.unit', read_only=True)
    seller_name = serializers.CharField(source='product.seller.shop_name', read_only=True)
    seller_id = serializers.IntegerField(source='product.seller.id', read_only=True)
    status_display = serializers.CharField(source='get_status_display', read_only=True)


class HoldSerializer(_ProductBits):
    class Meta:
        model = Hold
        fields = ['id', 'product', 'product_name', 'product_unit', 'seller_id', 'seller_name', 'quantity', 'status',
                  'status_display', 'hold_until', 'pickup_at', 'requires_payment', 'payment_reference',
                  'payment_verified', 'order', 'created_at']


class HoldCreateSerializer(serializers.Serializer):
    product_id = serializers.IntegerField()
    quantity = serializers.DecimalField(max_digits=10, decimal_places=2)
    pickup_at = serializers.DateTimeField(required=False, allow_null=True)
    payment_reference = serializers.CharField(required=False, allow_blank=True, max_length=64)


class CheckoutSerializer(serializers.Serializer):
    transaction_method = serializers.ChoiceField(choices=['DELIVERY', 'PICKUP', 'MEET_UP'], required=False)
    payment_method = serializers.CharField(required=False)
    recipient_name = serializers.CharField(required=False, allow_blank=True)
    recipient_phone = serializers.CharField(required=False, allow_blank=True)
    delivery_address = serializers.CharField(required=False, allow_blank=True)
    delivery_notes = serializers.CharField(required=False, allow_blank=True)
    meetup_details = serializers.CharField(required=False, allow_blank=True)
    delivery_latitude = serializers.DecimalField(max_digits=10, decimal_places=6, required=False)
    delivery_longitude = serializers.DecimalField(max_digits=10, decimal_places=6, required=False)

    def to_checkout(self):
        return {k: (str(v) if k in ('delivery_latitude', 'delivery_longitude') else v)
                for k, v in self.validated_data.items()}


class PreOrderSerializer(_ProductBits):
    balance_due = serializers.SerializerMethodField()
    order_number = serializers.CharField(source='order.order_number', read_only=True, default=None)

    class Meta:
        model = PreOrder
        fields = ['id', 'product', 'product_name', 'product_unit', 'seller_id', 'seller_name', 'quantity',
                  'unit_price', 'total', 'deposit_percent', 'deposit_amount', 'expected_harvest_date', 'status',
                  'status_display', 'payment_reference', 'paid_at', 'deposit_verified_at', 'filled_qty',
                  'applied_amount', 'refund_amount', 'refund_paid_at', 'forfeited_amount', 'order',
                  'order_number', 'balance_due', 'note', 'created_at']

    def get_balance_due(self, obj):
        due = obj.balance_due
        return None if due is None else str(due)


class SellerPreOrderSerializer(PreOrderSerializer):
    """The farmer sees the reservation, not the buyer's payment reference."""

    class Meta(PreOrderSerializer.Meta):
        fields = [f for f in PreOrderSerializer.Meta.fields if f not in ('payment_reference',)]


class PreOrderCreateSerializer(CheckoutSerializer):
    product_id = serializers.IntegerField()
    quantity = serializers.DecimalField(max_digits=10, decimal_places=2)
    payment_reference = serializers.CharField(required=False, allow_blank=True, max_length=64)

    def to_checkout(self):
        data = super().to_checkout()
        for k in ('product_id', 'quantity', 'payment_reference'):
            data.pop(k, None)
        return data
