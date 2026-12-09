from django.contrib import admin

from accounts.roles import MoneyAdminMixin
from django.utils.translation import gettext_lazy as _

from admin_ui.display import model_status_badge

from .models import Order, OrderItem


class OrderItemInline(admin.TabularInline):
    model = OrderItem
    extra = 0
    readonly_fields = ('product', 'seller', 'product_name', 'quantity', 'price', 'unit', 'total_price')


@admin.register(Order)
class OrderAdmin(MoneyAdminMixin, admin.ModelAdmin):
    list_display = (
        'order_number',
        'get_buyer_email',
        'status_badge',
        'payment_method',
        'total_amount',
        'created_at',
    )
    list_filter = ('status', 'payment_method', 'created_at')
    search_fields = ('order_number', 'user__email', 'user__name', 'recipient_name', 'recipient_phone')
    ordering = ('-created_at',)
    inlines = [OrderItemInline]

    fieldsets = (
        (_('Order Identification'), {
            'fields': ('order_number', 'user', 'status', 'payment_method')
        }),
        (_('Financial Summary'), {
            'fields': ('subtotal', 'shipping_fee', 'total_amount')
        }),
        (_('Delivery Details'), {
            'fields': (
                'recipient_name', 'recipient_phone', 'delivery_address',
                'delivery_latitude', 'delivery_longitude',
                'delivery_notes', 'tracking_number',
            )
        }),
        (_('Timestamps'), {
            'fields': ('created_at', 'updated_at')
        }),
    )
    readonly_fields = ('created_at', 'updated_at')

    @admin.display(description='Buyer Email', ordering='user__email')
    def get_buyer_email(self, obj):
        return obj.user.email

    @admin.display(description='Status', ordering='status')
    def status_badge(self, obj):
        return model_status_badge(obj)
