from rest_framework import serializers
from config.geo import InvalidCoordinates, clean_coordinate_pair
from .models import Address


class AddressSerializer(serializers.ModelSerializer):
    """
    Serializer for buyer delivery Address model.
    """
    formatted_address = serializers.CharField(read_only=True)
    user_id = serializers.IntegerField(source='user.id', read_only=True)

    class Meta:
        model = Address
        fields = [
            'id',
            'user_id',
            'full_name',
            'phone',
            'street',
            'barangay',
            'city',
            'province',
            'postal_code',
            'latitude',
            'longitude',
            'is_default',
            'formatted_address',
            'created_at',
            'updated_at',
        ]
        read_only_fields = ['id', 'user_id', 'formatted_address', 'created_at', 'updated_at']

    def validate_full_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Full name is required.")
        return value.strip()

    def validate_phone(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Phone number is required.")
        return value.strip()

    def validate_street(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Street address is required.")
        return value.strip()

    def validate_barangay(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Barangay is required.")
        return value.strip()

    def validate_city(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("City / Municipality is required.")
        return value.strip()

    def validate_province(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Province / Region is required.")
        return value.strip()

    def validate_postal_code(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Postal code is required.")
        return value.strip()

    def validate(self, attrs):
        """
        Coordinates are optional — addresses saved before the map picker have
        none — but when present they must be a valid, complete pair.
        """
        attrs = super().validate(attrs)

        if 'latitude' not in attrs and 'longitude' not in attrs:
            return attrs

        latitude = attrs.get('latitude', getattr(self.instance, 'latitude', None))
        longitude = attrs.get('longitude', getattr(self.instance, 'longitude', None))

        try:
            attrs['latitude'], attrs['longitude'] = clean_coordinate_pair(latitude, longitude)
        except InvalidCoordinates as error:
            raise serializers.ValidationError({'latitude': str(error)})

        return attrs

    def create(self, validated_data):
        request = self.context.get('request')
        if request and hasattr(request, 'user') and request.user.is_authenticated:
            validated_data['user'] = request.user
        return super().create(validated_data)
