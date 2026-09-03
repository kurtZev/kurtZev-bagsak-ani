from decimal import Decimal
from rest_framework import serializers
from accounts.serializers import UserSummarySerializer
from products.models import Product
from .models import Order, OrderItem


class OrderItemSerializer(serializers.ModelSerializer):
    seller_name = serializers.CharField(source='seller.shop_name', read_only=True)
    seller_id = serializers.IntegerField(source='seller.id', read_only=True)
    total_price = serializers.DecimalField(max_digits=10, decimal_places=2, read_only=True)

    class Meta:
        model = OrderItem
        fields = [
            'id',
            'product',
            'seller_id',
            'seller_name',
            'product_name',
            'quantity',
            'price',
            'unit',
            'image_url',
            'total_price',
        ]


class OrderSerializer(serializers.ModelSerializer):
    items = OrderItemSerializer(many=True, read_only=True)
    user = UserSummarySerializer(read_only=True)
    status_display = serializers.CharField(source='get_status_display', read_only=True)
    payment_method_display = serializers.CharField(source='get_payment_method_display', read_only=True)

    class Meta:
        model = Order
        fields = [
            'id',
            'order_number',
            'user',
            'status',
            'status_display',
            'payment_method',
            'payment_method_display',
            'subtotal',
            'shipping_fee',
            'total_amount',
            'recipient_name',
            'recipient_phone',
            'delivery_address',
            'delivery_notes',
            'tracking_number',
            'items',
            'created_at',
            'updated_at',
        ]


class OrderItemCreateInputSerializer(serializers.Serializer):
    product_id = serializers.IntegerField(required=False)
    product_name = serializers.CharField(max_length=255)
    quantity = serializers.DecimalField(max_digits=10, decimal_places=2)
    price = serializers.DecimalField(max_digits=10, decimal_places=2)
    unit = serializers.CharField(max_length=50, default='kg')
    image_url = serializers.CharField(max_length=500, required=False, allow_blank=True)
    seller_id = serializers.IntegerField(required=False, allow_null=True)


class OrderCreateSerializer(serializers.ModelSerializer):
    items = OrderItemCreateInputSerializer(many=True, write_only=True)

    class Meta:
        model = Order
        fields = [
            'id',
            'order_number',
            'payment_method',
            'subtotal',
            'shipping_fee',
            'total_amount',
            'recipient_name',
            'recipient_phone',
            'delivery_address',
            'delivery_notes',
            'items',
            'created_at',
        ]
        read_only_fields = ['id', 'order_number', 'created_at']

    def create(self, validated_data):
        items_data = validated_data.pop('items', [])
        user = self.context['request'].user

        # Auto-compute amounts if not sent
        subtotal = Decimal('0.00')
        for item in items_data:
            qty = Decimal(str(item.get('quantity', 1)))
            prc = Decimal(str(item.get('price', 0)))
            subtotal += qty * prc

        shipping_fee = validated_data.get('shipping_fee', Decimal('50.00'))
        total_amount = validated_data.get('total_amount', subtotal + shipping_fee)

        order = Order.objects.create(
            user=user,
            subtotal=subtotal,
            shipping_fee=shipping_fee,
            total_amount=total_amount,
            status=Order.Status.TO_SHIP,
            **validated_data
        )

        for item_data in items_data:
            product_id = item_data.get('product_id')
            product = None
            seller = None

            if product_id:
                product = Product.objects.filter(id=product_id).select_related('seller').first()
                if product:
                    seller = product.seller

            OrderItem.objects.create(
                order=order,
                product=product,
                seller=seller,
                product_name=item_data.get('product_name', getattr(product, 'name', 'Produce Item')),
                quantity=item_data.get('quantity', 1),
                price=item_data.get('price', getattr(product, 'price', 0)),
                unit=item_data.get('unit', getattr(product, 'unit', 'kg')),
                image_url=item_data.get('image_url', ''),
            )

        return order


class OrderStatusUpdateSerializer(serializers.ModelSerializer):
    class Meta:
        model = Order
        fields = ['status', 'tracking_number']
