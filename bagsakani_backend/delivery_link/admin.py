from django.contrib import admin

from .models import DeliveryBooking, WebhookReceipt


@admin.register(DeliveryBooking)
class DeliveryBookingAdmin(admin.ModelAdmin):
    list_display = ('id', 'order', 'seller', 'mode', 'status', 'delivery_id', 'quoted_fare', 'fare_amount', 'updated_at')
    list_filter = ('mode', 'status')
    raw_id_fields = ('order', 'seller')


@admin.register(WebhookReceipt)
class WebhookReceiptAdmin(admin.ModelAdmin):
    list_display = ('notification_id', 'event', 'delivery_id', 'received_at')
