from rest_framework import serializers
from .models import Notification, NotificationPreference, DeviceToken


class DeviceTokenSerializer(serializers.ModelSerializer):
    class Meta:
        model = DeviceToken
        fields = [
            'id',
            'token',
            'platform',
            'device_id',
            'is_active',
            'created_at',
            'updated_at',
        ]
        read_only_fields = ['id', 'is_active', 'created_at', 'updated_at']

    def validate_token(self, value):
        token = value.strip()
        if not token:
            raise serializers.ValidationError('Device token cannot be empty.')
        return token


class NotificationSerializer(serializers.ModelSerializer):
    """
    Serializes a notification for the user.
    Includes deep-link payload data, product/order references, and formatted relative time.
    """
    body = serializers.CharField(source='message', read_only=True)
    product_id = serializers.IntegerField(source='product.id', read_only=True, allow_null=True)
    product_name = serializers.CharField(source='product.name', read_only=True, allow_null=True)
    product_image = serializers.SerializerMethodField()
    related_order_id = serializers.IntegerField(source='related_order.id', read_only=True, allow_null=True)
    related_order_number = serializers.CharField(source='related_order.order_number', read_only=True, allow_null=True)
    related_message_id = serializers.IntegerField(source='related_message.id', read_only=True, allow_null=True)
    time_ago = serializers.SerializerMethodField()

    class Meta:
        model = Notification
        fields = [
            'id',
            'title',
            'message',
            'body',
            'notification_type',
            'data',
            'product_id',
            'product_name',
            'product_image',
            'related_order_id',
            'related_order_number',
            'related_message_id',
            'distance_km',
            'distance_tier',
            'interest_score',
            'is_read',
            'push_status',
            'time_ago',
            'created_at',
        ]
        read_only_fields = fields

    def get_product_image(self, obj):
        if obj.product and obj.product.image:
            request = self.context.get('request')
            if request:
                return request.build_absolute_uri(obj.product.image.url)
            return obj.product.image.url
        return None

    def get_time_ago(self, obj):
        from django.utils import timezone
        now = timezone.now()
        diff = now - obj.created_at
        seconds = int(diff.total_seconds())
        if seconds < 60:
            return "Just now"
        elif seconds < 3600:
            return f"{seconds // 60}m ago"
        elif seconds < 86400:
            return f"{seconds // 3600}h ago"
        else:
            days = seconds // 86400
            return f"{days}d ago"


class NotificationPreferenceSerializer(serializers.ModelSerializer):
    class Meta:
        model = NotificationPreference
        fields = [
            'order_updates_enabled',
            'new_messages_enabled',
            'new_orders_enabled',
            'bagsak_presyo_enabled',
            'product_notifications_enabled',
            'subscription_reminders_enabled',
            'promotions_enabled',
            'language',
            'max_hourly_notifications',
            'max_daily_notifications',
            'cooldown_minutes',
            'updated_at',
        ]
        read_only_fields = ['updated_at']

