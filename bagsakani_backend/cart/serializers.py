from decimal import Decimal
from rest_framework import serializers
from products.models import Product, ProductVariant
from products.serializers import ProductVariantSerializer
from .models import Cart, CartItem


class CartItemProductSerializer(serializers.ModelSerializer):
    """
    Nested product serializer inside cart items, reflecting live database attributes.
    """
    seller_name = serializers.CharField(source='seller.shop_name', read_only=True, default='')
    seller_id = serializers.IntegerField(source='seller.id', read_only=True, default=None)
    # Needed at checkout so the buyer only sees Delivery when the seller offers it.
    seller_delivery_enabled = serializers.BooleanField(
        source='seller.delivery_enabled', read_only=True, default=False
    )
    # Barangay and town only before an order (owner 2026-12-10); the order
    # carries the full pickup address.
    seller_pickup_area = serializers.SerializerMethodField()
    seller_phone = serializers.CharField(source='seller.phone', read_only=True, default='')
    category_name = serializers.CharField(source='category.name', read_only=True, default='')
    stock_quantity = serializers.DecimalField(source='quantity', max_digits=10, decimal_places=2, read_only=True)
    bulk_prices = serializers.SerializerMethodField()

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
            'is_preorder',
            'expected_harvest_date',
            # Shown at checkout so the buyer reads what the farmer said before ordering.
            'harvest_date',
            'condition_note',
            'preorder_quantity',
            'bulk_prices',
            'seller_id',
            'seller_name',
            'seller_delivery_enabled',
            'seller_pickup_area',
            'seller_phone',
            'category_name',
        ]
        read_only_fields = fields

    def get_seller_pickup_area(self, obj):
        from sellers.pickup import pickup_area

        return pickup_area(obj.seller) if obj.seller_id else ''

    def to_representation(self, instance):
        from sellers.pickup import contact_visible

        data = super().to_representation(instance)
        # Not before an order (owner 2026-12-10): the buyer chats in the app;
        # the order detail carries the farmer's number.
        if not instance.seller_id or not contact_visible(self.context, instance.seller):
            data.pop('seller_phone', None)
        return data

    def get_bulk_prices(self, obj):
        return [
            {'min_quantity': str(tier.min_quantity), 'unit_price': str(tier.unit_price)}
            for tier in obj.bulk_prices.all()
        ]


class CartItemSerializer(serializers.ModelSerializer):
    """
    Detailed CartItem serializer with nested product data and server-calculated subtotals.
    """
    product = CartItemProductSerializer(read_only=True)
    variant = ProductVariantSerializer(read_only=True)
    variant_label = serializers.CharField(source='variant.label', read_only=True, default='')
    unit_price = serializers.DecimalField(max_digits=10, decimal_places=2, read_only=True)
    standard_unit_price = serializers.DecimalField(max_digits=10, decimal_places=2, read_only=True)
    pricing_rule = serializers.SerializerMethodField()
    savings = serializers.SerializerMethodField()
    subtotal = serializers.DecimalField(max_digits=12, decimal_places=2, read_only=True)
    available_stock = serializers.DecimalField(max_digits=10, decimal_places=2, read_only=True)

    class Meta:
        model = CartItem
        fields = [
            'id',
            'product',
            'variant',
            'variant_label',
            'quantity',
            'unit_price',
            'standard_unit_price',
            'pricing_rule',
            'savings',
            'subtotal',
            'available_stock',
            'created_at',
            'updated_at',
        ]
        read_only_fields = [
            'id',
            'product',
            'variant',
            'variant_label',
            'unit_price',
            'standard_unit_price',
            'pricing_rule',
            'savings',
            'subtotal',
            'available_stock',
            'created_at',
            'updated_at',
        ]

    def get_pricing_rule(self, obj):
        return obj.price_quote.rule

    def get_savings(self, obj):
        q = obj.price_quote
        return str((q.savings_per_unit * q.quantity).quantize(Decimal('0.01')))


class CartItemAddSerializer(serializers.Serializer):
    """
    Serializer for POST /api/cart/items/
    Validates authenticated user, product existence, availability, and stock limits.
    Guarantees price, subtotal, and stock are always retrieved from DB.
    """
    product_id = serializers.IntegerField(required=True)
    variant_id = serializers.IntegerField(required=False, allow_null=True)
    quantity = serializers.IntegerField(required=False, default=1)

    def validate_quantity(self, value):
        if value is None or value <= 0:
            raise serializers.ValidationError("Quantity must be greater than 0.")
        return value

    def validate(self, attrs):
        product_id = attrs.get('product_id')
        variant_id = attrs.get('variant_id')
        quantity = attrs.get('quantity', 1)

        # 1. Validate product exists in database
        try:
            product = Product.objects.select_related('seller').get(id=product_id)
        except Product.DoesNotExist:
            raise serializers.ValidationError({"product_id": "Product does not exist."})

        # 2. Validate product availability (including listings hidden by the
        # seller's plan limit)
        from products.services.visibility import is_publicly_listed
        if not product.is_available or not is_publicly_listed(product):
            raise serializers.ValidationError({"product": "This product is currently unavailable."})

        # 3. Resolve the selected option and decide which stock pool applies
        active_variants = product.variants.filter(is_active=True)
        variant = None

        if variant_id:
            variant = active_variants.filter(id=variant_id).first()
            if variant is None:
                raise serializers.ValidationError(
                    {"variant_id": "The selected option is not available for this product."}
                )
        elif active_variants.exists():
            raise serializers.ValidationError(
                {"variant_id": "Please select a product option before adding to cart."}
            )

        if variant:
            available_stock = variant.stock
        elif product.is_preorder:
            available_stock = product.preorder_quantity or Decimal('0')
        else:
            available_stock = product.quantity
        if available_stock <= Decimal('0'):
            raise serializers.ValidationError({
                "quantity": "This option is out of stock." if variant else "This product is out of stock."
            })

        # 4. Check existing cart quantity for this user + product + option
        request = self.context.get('request')
        user = request.user if request else None

        if user and user.is_authenticated:
            cart, _ = Cart.objects.get_or_create(user=user)
            existing_item = CartItem.objects.filter(
                cart=cart, product=product, variant=variant
            ).first()
            existing_qty = existing_item.quantity if existing_item else 0
            total_qty = existing_qty + quantity

            if Decimal(total_qty) > available_stock:
                raise serializers.ValidationError({
                    "quantity": (
                        f"Requested total quantity ({total_qty}) exceeds available stock. "
                        f"Only {int(available_stock)} available in stock."
                    )
                })

            attrs['cart'] = cart
            attrs['product'] = product
            attrs['variant'] = variant
            attrs['existing_item'] = existing_item

        return attrs

    def create(self, validated_data):
        cart = validated_data['cart']
        product = validated_data['product']
        variant = validated_data.get('variant')
        quantity = validated_data['quantity']
        existing_item = validated_data.get('existing_item')

        # Add-to-cart event for the seller's store analytics.
        from products.models import ProductInteraction
        if cart.user_id != product.seller.user_id:
            ProductInteraction.objects.create(
                user=cart.user,
                product=product,
                category=product.category,
                seller=product.seller,
                interaction_type=ProductInteraction.InteractionType.CART,
            )

        if existing_item:
            existing_item.quantity += quantity
            existing_item.save(update_fields=['quantity', 'updated_at'])
            item = existing_item
        else:
            item = CartItem.objects.create(cart=cart, product=product, variant=variant, quantity=quantity)
        # The price the buyer just saw on the product page is the agreed price.
        from orders.price_guard import refresh_cart_snapshot

        refresh_cart_snapshot([item])
        return item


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

            # Validate requested quantity does not exceed DB stock (per option when set)
            available_stock = cart_item.available_stock
            if Decimal(value) > available_stock:
                raise serializers.ValidationError(
                    f"Requested quantity ({value}) exceeds available stock. "
                    f"Only {int(available_stock)} available in stock."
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
