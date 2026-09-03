from decimal import Decimal
from rest_framework import serializers
from products.models import Product
from .models import Cart, CartItem


class CartItemProductSerializer(serializers.ModelSerializer):
    """
    Nested product serializer inside cart items, reflecting live database attributes.
    """
    seller_name = serializers.CharField(source='seller.shop_name', read_only=True, default='')
    seller_id = serializers.IntegerField(source='seller.id', read_only=True, default=None)
    category_name = serializers.CharField(source='category.name', read_only=True, default='')
    stock_quantity = serializers.DecimalField(source='quantity', max_digits=10, decimal_places=2, read_only=True)

    class Meta:
        model = Product
        fields = [
            'id',
            'name',
            'description',
            'price',
            'quantity',
            'stock_quantity',
            'unit',
            'image',
            'is_available',
            'seller_id',
            'seller_name',
            'category_name',
        ]
        read_only_fields = fields


class CartItemSerializer(serializers.ModelSerializer):
    """
    Detailed CartItem serializer with nested product data and server-calculated subtotals.
    """
    product = CartItemProductSerializer(read_only=True)
    unit_price = serializers.DecimalField(max_digits=10, decimal_places=2, read_only=True)
    subtotal = serializers.DecimalField(max_digits=12, decimal_places=2, read_only=True)

    class Meta:
        model = CartItem
        fields = [
            'id',
            'product',
            'quantity',
            'unit_price',
            'subtotal',
            'created_at',
            'updated_at',
        ]
        read_only_fields = [
            'id',
            'product',
            'unit_price',
            'subtotal',
            'created_at',
            'updated_at',
        ]


class CartItemAddSerializer(serializers.Serializer):
    """
    Serializer for POST /api/cart/items/
    Validates authenticated user, product existence, availability, and stock limits.
    Guarantees price, subtotal, and stock are always retrieved from DB.
    """
    product_id = serializers.IntegerField(required=True)
    quantity = serializers.IntegerField(required=False, default=1)

    def validate_quantity(self, value):
        if value is None or value <= 0:
            raise serializers.ValidationError("Quantity must be greater than 0.")
        return value

    def validate(self, attrs):
        product_id = attrs.get('product_id')
        quantity = attrs.get('quantity', 1)

        # 1. Validate product exists in database
        try:
            product = Product.objects.select_related('seller').get(id=product_id)
        except Product.DoesNotExist:
            raise serializers.ValidationError({"product_id": "Product does not exist."})

        # 2. Validate product availability
        if not product.is_available:
            raise serializers.ValidationError({"product": "This product is currently unavailable."})

        # 3. Check stock availability from database
        if product.quantity <= Decimal('0'):
            raise serializers.ValidationError({"quantity": "This product is out of stock."})

        # 4. Check existing cart quantity for this user + product
        request = self.context.get('request')
        user = request.user if request else None

        if user and user.is_authenticated:
            cart, _ = Cart.objects.get_or_create(user=user)
            existing_item = CartItem.objects.filter(cart=cart, product=product).first()
            existing_qty = existing_item.quantity if existing_item else 0
            total_qty = existing_qty + quantity

            if Decimal(total_qty) > product.quantity:
                available_stock = int(product.quantity)
                raise serializers.ValidationError({
                    "quantity": (
                        f"Requested total quantity ({total_qty}) exceeds available stock. "
                        f"Only {available_stock} available in stock."
                    )
                })

            attrs['cart'] = cart
            attrs['product'] = product
            attrs['existing_item'] = existing_item

        return attrs

    def create(self, validated_data):
        cart = validated_data['cart']
        product = validated_data['product']
        quantity = validated_data['quantity']
        existing_item = validated_data.get('existing_item')

        if existing_item:
            existing_item.quantity += quantity
            existing_item.save(update_fields=['quantity', 'updated_at'])
            return existing_item

        return CartItem.objects.create(
            cart=cart,
            product=product,
            quantity=quantity
        )


class CartItemUpdateSerializer(serializers.ModelSerializer):
    """
    Serializer for PATCH /api/cart/items/{id}/
    Validates quantity > 0 and quantity <= database stock.
    """
    quantity = serializers.IntegerField(required=True)

    class Meta:
        model = CartItem
        fields = ['quantity']

    def validate_quantity(self, value):
        if value is None or value <= 0:
            raise serializers.ValidationError("Quantity must be greater than 0.")

        cart_item = self.instance
        if cart_item:
            product = cart_item.product
            # Validate product is still available
            if not product.is_available:
                raise serializers.ValidationError("This product is currently unavailable.")

            # Validate requested quantity does not exceed DB stock
            if Decimal(value) > product.quantity:
                available_stock = int(product.quantity)
                raise serializers.ValidationError(
                    f"Requested quantity ({value}) exceeds available stock. "
                    f"Only {available_stock} available in stock."
                )

        return value

    def update(self, instance, validated_data):
        instance.quantity = validated_data['quantity']
        instance.save(update_fields=['quantity', 'updated_at'])
        return instance


class CartSerializer(serializers.ModelSerializer):
    """
    Serializer for Cart representation (GET /api/cart/) with all items and computed subtotal.
    """
    items = CartItemSerializer(many=True, read_only=True)
    total_items = serializers.IntegerField(read_only=True)
    total_unique_items = serializers.IntegerField(read_only=True)
    subtotal = serializers.DecimalField(max_digits=12, decimal_places=2, read_only=True)
    user = serializers.PrimaryKeyRelatedField(read_only=True)

    class Meta:
        model = Cart
        fields = [
            'id',
            'user',
            'items',
            'total_items',
            'total_unique_items',
            'subtotal',
            'created_at',
            'updated_at',
        ]
        read_only_fields = fields
