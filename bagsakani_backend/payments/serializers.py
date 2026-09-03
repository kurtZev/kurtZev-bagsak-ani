import re
from rest_framework import serializers
from .models import PaymentMethod


class PaymentMethodSerializer(serializers.ModelSerializer):
    """
    Serializer for PaymentMethod instances with strict security validation.
    """
    PROHIBITED_SENSITIVE_FIELDS = {
        'card_number', 'full_card_number', 'pan', 'account_number',
        'cvv', 'cvc', 'security_code', 'pin', 'card_pin',
        'password', 'banking_password', 'secret',
    }

    class Meta:
        model = PaymentMethod
        fields = [
            'id',
            'payment_type',
            'provider',
            'display_name',
            'last_four',
            'is_default',
            'created_at',
            'updated_at',
        ]
        read_only_fields = ['id', 'created_at', 'updated_at']

    def validate(self, attrs):
        # 1. Enforce strict prohibition of sensitive card/banking credentials
        initial_data = getattr(self, 'initial_data', {})
        if isinstance(initial_data, dict):
            found_sensitive = [
                key for key in initial_data.keys()
                if key.lower() in self.PROHIBITED_SENSITIVE_FIELDS
            ]
            if found_sensitive:
                raise serializers.ValidationError(
                    {
                        "security_error": (
                            "Storing sensitive payment credentials (full card numbers, CVVs, "
                            "PINs, or passwords) is strictly prohibited. "
                            f"Disallowed fields received: {', '.join(found_sensitive)}."
                        )
                    }
                )

        # 2. Validate last_four formatting
        last_four = attrs.get('last_four', getattr(self.instance, 'last_four', ''))
        if last_four:
            last_four_str = str(last_four).strip()
            if len(last_four_str) > 4:
                raise serializers.ValidationError(
                    {"last_four": "Only the last 4 digits may be stored."}
                )
            if not re.match(r'^\d{0,4}$', last_four_str):
                raise serializers.ValidationError(
                    {"last_four": "Last four digits must contain numbers only."}
                )
            attrs['last_four'] = last_four_str

        # 3. Clean string inputs
        if 'provider' in attrs:
            attrs['provider'] = attrs['provider'].strip()
        if 'display_name' in attrs:
            attrs['display_name'] = attrs['display_name'].strip()

        return attrs

    def create(self, validated_data):
        user = self.context['request'].user
        return PaymentMethod.objects.create(user=user, **validated_data)
