import re
from rest_framework import serializers
from accounts.serializers import UserSummarySerializer
from .models import SellerProfile


class SellerProfileSerializer(serializers.ModelSerializer):
    """
    Serializer for SellerProfile representation.
    """
    user = UserSummarySerializer(read_only=True)
    seller_type_display = serializers.CharField(source='get_seller_type_display', read_only=True)

    class Meta:
        model = SellerProfile
        fields = [
            'id',
            'user',
            'shop_name',
            'owner_name',
            'seller_type',
            'seller_type_display',
            'produce_type',
            'description',
            'phone',
            'address',
            'shop_image',
            'verification_doc_type',
            'id_or_permit_number',
            'verification_document',
            'status',
            'rejection_reason',
            'created_at',
            'updated_at',
        ]
        read_only_fields = [
            'id',
            'user',
            'status',
            'rejection_reason',
            'created_at',
            'updated_at',
        ]


class SellerPublicSerializer(serializers.ModelSerializer):
    """
    Public shop serializer for viewing approved seller shops.
    """
    user = UserSummarySerializer(read_only=True)
    seller_type_display = serializers.CharField(source='get_seller_type_display', read_only=True)

    class Meta:
        model = SellerProfile
        fields = [
            'id',
            'user',
            'shop_name',
            'owner_name',
            'seller_type',
            'seller_type_display',
            'produce_type',
            'description',
            'phone',
            'address',
            'shop_image',
            'created_at',
        ]


class SellerRegistrationSerializer(serializers.ModelSerializer):
    """
    Serializer for BUYER submitting a seller registration application.
    Supports 2-tier verification: Farmer vs Business.
    """
    farm_name = serializers.CharField(source='shop_name', required=False)
    location = serializers.CharField(source='address', required=False)

    class Meta:
        model = SellerProfile
        fields = [
            'id',
            'shop_name',
            'farm_name',
            'owner_name',
            'seller_type',
            'produce_type',
            'description',
            'phone',
            'address',
            'location',
            'verification_doc_type',
            'id_or_permit_number',
            'verification_document',
            'status',
            'created_at',
        ]
        read_only_fields = ['id', 'status', 'created_at']

    def validate_shop_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Farm or Shop name is required.")
        if len(value.strip()) < 2:
            raise serializers.ValidationError("Name must be at least 2 characters long.")
        return value.strip()

    def validate_owner_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Owner / Representative name is required.")
        return value.strip()

    def validate_produce_type(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Produce type is required.")
        return value.strip()

    def validate_address(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Farm location / store address is required.")
        return value.strip()

    def validate_id_or_permit_number(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Verification document/permit number is required.")
        return value.strip()

    def validate_phone(self, value):
        if value:
            cleaned = re.sub(r'[\s\-()]', '', value)
            if not re.match(r'^(\+?63|0)9\d{9}$', cleaned) and not re.match(r'^\+?\d{10,15}$', cleaned):
                raise serializers.ValidationError(
                    "Invalid phone number format. Please provide a valid phone number."
                )
            return cleaned
        return value

    def validate(self, attrs):
        request = self.context.get('request')
        if not request or not request.user or not request.user.is_authenticated:
            raise serializers.ValidationError("Authentication is required to register as a seller.")

        user = request.user

        # Prevent duplicate registration if already approved
        existing = SellerProfile.objects.filter(user=user).first()
        if existing and existing.status == SellerProfile.Status.APPROVED:
            raise serializers.ValidationError(
                "You are already an approved seller with an active seller profile."
            )

        return attrs

    def create(self, validated_data):
        user = self.context['request'].user
        if not validated_data.get('phone') and user.phone:
            validated_data['phone'] = user.phone

        # Handle updating existing profile (e.g. re-application or pending)
        existing = SellerProfile.objects.filter(user=user).first()
        if existing:
            for key, val in validated_data.items():
                setattr(existing, key, val)
            existing.status = SellerProfile.Status.PENDING
            existing.rejection_reason = None
            existing.save()
            return existing

        seller_profile = SellerProfile.objects.create(
            user=user,
            status=SellerProfile.Status.PENDING,
            **validated_data
        )
        return seller_profile


class SellerRejectionSerializer(serializers.Serializer):
    """
    Serializer for admin rejecting a seller application.
    """
    reason = serializers.CharField(
        required=False,
        allow_blank=True,
        max_length=1000,
        help_text="Optional reason for rejection."
    )
