from decimal import Decimal
from PIL import Image as PILImage
from rest_framework import serializers
from sellers.serializers import SellerPublicSerializer
from sellers.models import SellerProfile
from .models import Category, Product


def validate_image_file(image_file, max_size_mb=5):
    if not image_file:
        return image_file

    if image_file.size > max_size_mb * 1024 * 1024:
        raise serializers.ValidationError(
            f"Image file size cannot exceed {max_size_mb}MB."
        )

    try:
        image = PILImage.open(image_file)
        image.verify()
        image_file.seek(0)
    except Exception:
        raise serializers.ValidationError("Uploaded file is not a valid or readable image.")

    return image_file


class CategorySerializer(serializers.ModelSerializer):
    class Meta:
        model = Category
        fields = [
            'id',
            'name',
            'description',
            'image',
            'is_active',
            'created_at',
            'updated_at',
        ]
        read_only_fields = ['id', 'created_at', 'updated_at']

    def validate_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Category name cannot be blank.")
        return value.strip()

    def validate_image(self, value):
        return validate_image_file(value)


class CategorySummarySerializer(serializers.ModelSerializer):
    class Meta:
        model = Category
        fields = ['id', 'name', 'image']


class ProductSerializer(serializers.ModelSerializer):
    seller = SellerPublicSerializer(read_only=True)
    category = CategorySummarySerializer(read_only=True)
    category_id = serializers.PrimaryKeyRelatedField(
        queryset=Category.objects.filter(is_active=True),
        source='category',
        write_only=True,
        required=False,
        allow_null=True
    )
    seller_id = serializers.PrimaryKeyRelatedField(
        queryset=SellerProfile.objects.filter(status=SellerProfile.Status.APPROVED),
        source='seller',
        write_only=True,
        required=False,
        help_text="Allowed for admin to assign product to specific seller."
    )

    class Meta:
        model = Product
        fields = [
            'id',
            'seller',
            'seller_id',
            'category',
            'category_id',
            'name',
            'description',
            'price',
            'quantity',
            'unit',
            'image',
            'harvest_date',
            'available_for_delivery',
            'is_available',
            'created_at',
            'updated_at',
        ]
        read_only_fields = ['id', 'seller', 'category', 'created_at', 'updated_at']

    def validate_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Product name is required.")
        if len(value.strip()) < 2:
            raise serializers.ValidationError("Product name must be at least 2 characters long.")
        return value.strip()

    def validate_price(self, value):
        if value is None or value <= Decimal('0'):
            raise serializers.ValidationError("Price must be greater than 0.")
        return value

    def validate_quantity(self, value):
        if value is None or value < Decimal('0'):
            raise serializers.ValidationError("Quantity cannot be negative.")
        return value

    def validate_unit(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Unit of measure is required (e.g., kg, piece, sack).")
        return value.strip()

    def validate_image(self, value):
        return validate_image_file(value)

    def create(self, validated_data):
        request = self.context.get('request')
        user = request.user if request else None

        # Determine seller
        if 'seller' not in validated_data:
            if user and hasattr(user, 'seller_profile') and user.seller_profile.status == SellerProfile.Status.APPROVED:
                validated_data['seller'] = user.seller_profile
            else:
                raise serializers.ValidationError({"seller": "An approved seller profile is required to create a product."})

        return super().create(validated_data)
